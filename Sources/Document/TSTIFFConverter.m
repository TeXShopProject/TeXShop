#import "TSTIFFConverter.h"
#import <Accelerate/Accelerate.h>
#import <ImageIO/ImageIO.h>
#include <errno.h>
#include <fcntl.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

#pragma mark Problems

@interface TSTIFFProblem ()
@property (nonatomic, readwrite) TSTIFFProblemKind kind;
@property (nonatomic, readwrite, copy) NSString *input;
@property (nonatomic, readwrite) NSInteger page;
@property (nonatomic, readwrite, copy, nullable) NSString *output;
@property (nonatomic, readwrite, copy, nullable) NSString *otherInput;
@property (nonatomic, readwrite, copy) NSString *reason;
@end

@implementation TSTIFFProblem
@end

static TSTIFFProblem *TSProblem(TSTIFFProblemKind kind, NSString *input, NSInteger page, NSString *_Nullable output,
                                NSString *_Nullable otherInput, NSString *reason)
{
    TSTIFFProblem *problem = [[TSTIFFProblem alloc] init];
    problem.kind = kind;
    problem.input = input;
    problem.page = page;
    problem.output = output;
    problem.otherInput = otherInput;
    problem.reason = reason;
    return problem;
}

static NSString *TSErrorText(int error)
{
    return [NSString stringWithUTF8String:strerror(error)] ?: [NSString stringWithFormat:@"%d", error];
}

#pragma mark File identities

// A file as the file system knows it, whatever name leads to it.
typedef struct {
    dev_t device;
    ino_t inode;
} TSFileIdentity;

@interface TSIdentityList : NSObject
- (void)add:(TSFileIdentity)identity owner:(NSString *)owner;
- (nullable NSString *)ownerOf:(TSFileIdentity)identity;
@end

@implementation TSIdentityList {
    NSMutableArray<NSValue *> *_identities;
    NSMutableArray<NSString *> *_owners;
}

- (instancetype)init
{
    if ((self = [super init])) {
        _identities = [NSMutableArray array];
        _owners = [NSMutableArray array];
    }
    return self;
}

- (void)add:(TSFileIdentity)identity owner:(NSString *)owner
{
    [_identities addObject:[NSValue valueWithBytes:&identity objCType:@encode(TSFileIdentity)]];
    [_owners addObject:owner];
}

- (nullable NSString *)ownerOf:(TSFileIdentity)identity
{
    for (NSUInteger i = 0; i < _identities.count; i++) {
        TSFileIdentity known;
        [_identities[i] getValue:&known size:sizeof(known)];
        if ((known.device == identity.device) && (known.inode == identity.inode))
            return _owners[i];
    }
    return nil;
}

@end

static TSFileIdentity TSIdentityOfStat(const struct stat *info)
{
    TSFileIdentity identity = { info->st_dev, info->st_ino };
    return identity;
}

#pragma mark Reading through the opened file

// ImageIO reads the TIFF through the descriptor that was opened and checked, never by its name again.
static size_t TSReadAtPosition(void *info, void *buffer, off_t position, size_t count)
{
    int descriptor = *(int *)info;
    size_t done = 0;
    while (done < count) {
        ssize_t got = pread(descriptor, (char *)buffer + done, count - done, position + (off_t)done);
        if (got > 0)
            done += (size_t)got;
        else if ((got < 0) && (errno == EINTR))
            continue;
        else
            break;
    }
    return done;
}

static void TSCloseDescriptor(void *info)
{
    close(*(int *)info);
    free(info);
}

#pragma mark Pixels of a rotated page

// A page whose orientation is not 1 is turned into straight alpha Gray+alpha or RGBA of 8 or 16 bits, turned
// and mirrored with vImage, and written without an orientation.
static CGColorSpaceRef _Nullable TSOutputColorSpace(CGImageRef image, BOOL *gray) CF_RETURNS_RETAINED;
static CGColorSpaceRef _Nullable TSOutputColorSpace(CGImageRef image, BOOL *gray)
{
    CGColorSpaceRef space = CGImageGetColorSpace(image);
    if ((space != NULL) && (CGColorSpaceGetModel(space) == kCGColorSpaceModelIndexed))
        space = CGColorSpaceGetBaseColorSpace(space);
    CGColorSpaceModel model = (space != NULL) ? CGColorSpaceGetModel(space) : kCGColorSpaceModelUnknown;
    *gray = (model == kCGColorSpaceModelMonochrome);
    if ((model == kCGColorSpaceModelMonochrome) || (model == kCGColorSpaceModelRGB))
        return CGColorSpaceRetain(space);
    *gray = NO;
    return CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
}

static vImage_Error TSRotate(const vImage_Buffer *from, vImage_Buffer *to, size_t bitsPerPixel, uint8_t rotation)
{
    const uint16_t back[4] = {0, 0, 0, 0};
    switch (bitsPerPixel) {
        case 16: return vImageRotate90_Planar16U(from, to, rotation, 0, kvImageNoFlags);
        case 32: return vImageRotate90_ARGB8888(from, to, rotation, (const uint8_t *)back, kvImageNoFlags);
        case 64: return vImageRotate90_ARGB16U(from, to, rotation, back, kvImageNoFlags);
        default: return kvImageInvalidParameter;
    }
}

static vImage_Error TSMirror(const vImage_Buffer *from, vImage_Buffer *to, size_t bitsPerPixel, BOOL horizontal)
{
    switch (bitsPerPixel) {
        case 16: return horizontal ? vImageHorizontalReflect_Planar16U(from, to, kvImageNoFlags) : vImageVerticalReflect_Planar16U(from, to, kvImageNoFlags);
        case 32: return horizontal ? vImageHorizontalReflect_ARGB8888(from, to, kvImageNoFlags) : vImageVerticalReflect_ARGB8888(from, to, kvImageNoFlags);
        case 64: return horizontal ? vImageHorizontalReflect_ARGB16U(from, to, kvImageNoFlags) : vImageVerticalReflect_ARGB16U(from, to, kvImageNoFlags);
        default: return kvImageInvalidParameter;
    }
}

// Pixels are moved, never computed: a pixel of 16, 32 or 64 bits is moved as one value.
static vImage_Error TSTurnBuffer(const vImage_Buffer *source, vImage_Buffer *destination, size_t bitsPerPixel,
                                 uint8_t rotation, BOOL horizontal, BOOL vertical)
{
    BOOL mirror = horizontal || vertical;
    if (!mirror)
        return TSRotate(source, destination, bitsPerPixel, rotation);
    if (rotation == kRotate0DegreesClockwise)
        return TSMirror(source, destination, bitsPerPixel, horizontal);
    vImage_Buffer middle = {0};
    vImage_Error error = vImageBuffer_Init(&middle, destination->height, destination->width, (uint32_t)bitsPerPixel, kvImageNoFlags);
    if (error != kvImageNoError)
        return error;
    error = TSRotate(source, &middle, bitsPerPixel, rotation);
    if (error == kvImageNoError)
        error = TSMirror(&middle, destination, bitsPerPixel, horizontal);
    free(middle.data);
    return error;
}

// The image of a page as it is shown: orientation 2-8 applied. NULL when its pixels cannot be converted.
static CGImageRef _Nullable TSOrientedImage(CGImageRef image, int orientation) CF_RETURNS_RETAINED;
static CGImageRef _Nullable TSOrientedImage(CGImageRef image, int orientation)
{
    BOOL gray = NO;
    CGColorSpaceRef space = TSOutputColorSpace(image, &gray);
    if (space == NULL)
        return NULL;
    uint32_t component = (CGImageGetBitsPerComponent(image) > 8) ? 16 : 8;
    uint32_t channels = gray ? 2 : 4;
    CGBitmapInfo info = (CGBitmapInfo)kCGImageAlphaLast | ((component == 16) ? kCGBitmapByteOrder16Host : kCGBitmapByteOrderDefault);
    vImage_CGImageFormat format = {
        .bitsPerComponent = component,
        .bitsPerPixel = component * channels,
        .colorSpace = space,
        .bitmapInfo = info,
        .version = 0,
        .decode = NULL,
        .renderingIntent = kCGRenderingIntentDefault,
    };
    vImage_Buffer source = {0};
    CGImageRef result = NULL;
    if (vImageBuffer_InitWithCGImage(&source, &format, NULL, image, kvImageNoFlags) == kvImageNoError) {
        // Orientation  rotation (clockwise)  then mirror
        //   2          0                     horizontal
        //   3          180
        //   4          0                     vertical
        //   5          90                    horizontal
        //   6          90
        //   7          90                    vertical
        //   8          270
        uint8_t rotation = kRotate0DegreesClockwise;
        BOOL horizontal = NO, vertical = NO;
        switch (orientation) {
            case 2: horizontal = YES; break;
            case 3: rotation = kRotate180DegreesClockwise; break;
            case 4: vertical = YES; break;
            case 5: rotation = kRotate90DegreesClockwise; horizontal = YES; break;
            case 6: rotation = kRotate90DegreesClockwise; break;
            case 7: rotation = kRotate90DegreesClockwise; vertical = YES; break;
            case 8: rotation = kRotate270DegreesClockwise; break;
            default: break;
        }
        BOOL swap = (orientation >= 5);
        vImage_Buffer turned = {0};
        vImagePixelCount width = swap ? source.height : source.width;
        vImagePixelCount height = swap ? source.width : source.height;
        if (vImageBuffer_Init(&turned, height, width, format.bitsPerPixel, kvImageNoFlags) == kvImageNoError) {
            if (TSTurnBuffer(&source, &turned, format.bitsPerPixel, rotation, horizontal, vertical) == kvImageNoError) {
                vImage_Error error = kvImageNoError;
                result = vImageCreateCGImageFromBuffer(&turned, &format, NULL, NULL, kvImageNoFlags, &error);
                if (error != kvImageNoError && result != NULL) {
                    CGImageRelease(result);
                    result = NULL;
                }
            }
            free(turned.data);
        }
        free(source.data);
    }
    CGColorSpaceRelease(space);
    return result;
}

#pragma mark Conversion

static void (^TSStageHook)(TSTIFFConversionStage, NSString *);

@implementation TSTIFFConverter

+ (dispatch_queue_t)queue
{
    static dispatch_queue_t queue;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ queue = dispatch_queue_create("TeXShop.ConvertTIFF", DISPATCH_QUEUE_SERIAL); });
    return queue;
}

+ (void (^)(TSTIFFConversionStage, NSString *))stageHook
{
    return TSStageHook;
}

+ (void)setStageHook:(void (^)(TSTIFFConversionStage, NSString *))hook
{
    TSStageHook = [hook copy];
}

+ (NSArray<NSString *> *)outputPathsForInput:(NSString *)path pageCount:(NSInteger)count
{
    NSString *base = [path stringByDeletingPathExtension];
    if (count == 1)
        return @[[base stringByAppendingPathExtension:@"png"]];
    NSMutableArray<NSString *> *outputs = [NSMutableArray array];
    for (NSInteger page = 0; page < count; page++)
        [outputs addObject:[[base stringByAppendingFormat:@"-%ld", (long)page] stringByAppendingPathExtension:@"png"]];
    return outputs;
}

+ (NSArray<TSTIFFProblem *> *)convertFiles:(NSArray<NSString *> *)paths
{
    NSMutableArray<TSTIFFProblem *> *problems = [NSMutableArray array];
    // What the replacement of an existing file is checked against: each selected TIFF as it was found
    // before the conversion and as it was read, and the PNG files written in this conversion.
    TSIdentityList *startIdentities = [[TSIdentityList alloc] init];
    TSIdentityList *readIdentities = [[TSIdentityList alloc] init];
    TSIdentityList *written = [[TSIdentityList alloc] init];
    NSMutableSet<NSString *> *available = [NSMutableSet set];
    for (NSString *path in paths) {
        struct stat info;
        if (stat(path.fileSystemRepresentation, &info) == 0) {
            [startIdentities add:TSIdentityOfStat(&info) owner:path];
            [available addObject:path];
        } else {
            [problems addObject:TSProblem(TSTIFFProblemFailed, path, NSNotFound, nil, nil, TSErrorText(errno))];
        }
    }
    for (NSString *path in paths) {
        if (![available containsObject:path])
            continue;
        @autoreleasepool {
            [self convertFile:path selection:paths starts:startIdentities reads:readIdentities written:written problems:problems];
        }
    }
    return problems;
}

+ (void)convertFile:(NSString *)path selection:(NSArray<NSString *> *)selection starts:(TSIdentityList *)starts
              reads:(TSIdentityList *)reads written:(TSIdentityList *)written problems:(NSMutableArray<TSTIFFProblem *> *)problems
{
    if (TSStageHook != nil)
        TSStageHook(TSTIFFStageBeforeOpening, path);
    // Not waiting on a FIFO or a device: only a regular file is read.
    int descriptor = open(path.fileSystemRepresentation, O_RDONLY | O_NONBLOCK);
    if (descriptor < 0) {
        [problems addObject:TSProblem(TSTIFFProblemFailed, path, NSNotFound, nil, nil, TSErrorText(errno))];
        return;
    }
    struct stat info;
    if (fstat(descriptor, &info) != 0) {
        int error = errno;
        close(descriptor);
        [problems addObject:TSProblem(TSTIFFProblemFailed, path, NSNotFound, nil, nil, TSErrorText(error))];
        return;
    }
    if (!S_ISREG(info.st_mode)) {
        close(descriptor);
        [problems addObject:TSProblem(TSTIFFProblemFailed, path, NSNotFound, nil, nil,
                                      NSLocalizedString(@"It is not a regular file.", @"Convert TIFF: the chosen item is not a file"))];
        return;
    }
    [reads add:TSIdentityOfStat(&info) owner:path];
    if (TSStageHook != nil)
        TSStageHook(TSTIFFStageOpened, path);

    int *descriptorBox = malloc(sizeof(int));
    if (descriptorBox == NULL) {
        close(descriptor);
        [problems addObject:TSProblem(TSTIFFProblemFailed, path, NSNotFound, nil, nil, TSErrorText(ENOMEM))];
        return;
    }
    *descriptorBox = descriptor;
    CGDataProviderDirectCallbacks callbacks = { 0, NULL, NULL, TSReadAtPosition, TSCloseDescriptor };
    CGDataProviderRef provider = CGDataProviderCreateDirect(descriptorBox, info.st_size, &callbacks);
    if (provider == NULL) {
        TSCloseDescriptor(descriptorBox);
        [problems addObject:TSProblem(TSTIFFProblemFailed, path, NSNotFound, nil, nil,
                                      NSLocalizedString(@"The file could not be read.", @"Convert TIFF"))];
        return;
    }
    CGImageSourceRef source = CGImageSourceCreateWithDataProvider(provider, NULL);
    CGDataProviderRelease(provider);
    size_t count = (source != NULL) ? CGImageSourceGetCount(source) : 0;
    if (count == 0) {
        if (source != NULL)
            CFRelease(source);
        [problems addObject:TSProblem(TSTIFFProblemFailed, path, NSNotFound, nil, nil,
                                      NSLocalizedString(@"It contains no image.", @"Convert TIFF"))];
        return;
    }
    NSArray<NSString *> *outputs = [self outputPathsForInput:path pageCount:(NSInteger)count];
    for (size_t page = 0; page < count; page++) {
        @autoreleasepool {
            TSTIFFProblem *problem = [self writePage:page ofSource:source input:path output:outputs[page]
                                           selection:selection starts:starts reads:reads written:written];
            if (problem != nil)
                [problems addObject:problem];
        }
    }
    // The descriptor is closed when ImageIO lets go of the data.
    CFRelease(source);
}

// ImageIO writes the PNG through this consumer straight into the temporary file. A failed write is kept, and
// ImageIO is told that nothing was written, so that it stops.
typedef struct {
    int descriptor;
    int error;
} TSWriteTarget;

static size_t TSWriteToDescriptor(void *info, const void *buffer, size_t count)
{
    TSWriteTarget *target = info;
    if (target->error != 0)
        return 0;
    const char *bytes = buffer;
    size_t left = count;
    while (left > 0) {
        ssize_t done = write(target->descriptor, bytes, left);
        if (done > 0) {
            bytes += done;
            left -= (size_t)done;
        } else if ((done < 0) && (errno == EINTR)) {
            continue;
        } else {
            target->error = (done < 0) ? errno : EIO;
            return 0;
        }
    }
    return count;
}

+ (nullable TSTIFFProblem *)writePage:(size_t)page ofSource:(CGImageSourceRef)source input:(NSString *)input output:(NSString *)output
                            selection:(NSArray<NSString *> *)selection starts:(TSIdentityList *)starts reads:(TSIdentityList *)reads
                              written:(TSIdentityList *)written
{
    NSInteger number = (NSInteger)page;
    CGImageRef image = CGImageSourceCreateImageAtIndex(source, page, NULL);
    if ((image == NULL) || (CGImageSourceGetStatusAtIndex(source, page) != kCGImageStatusComplete)) {
        CGImageRelease(image);
        return TSProblem(TSTIFFProblemFailed, input, number, output, nil, NSLocalizedString(@"The image could not be read.", @"Convert TIFF"));
    }
    NSDictionary *properties = CFBridgingRelease(CGImageSourceCopyPropertiesAtIndex(source, page, NULL));
    int orientation = [properties[(NSString *)kCGImagePropertyOrientation] intValue];

    // The temporary file is in the folder of the PNG, so that rename(2) replaces it in one step. Its name is short
    // and fixed apart from a UUID, so that it fits wherever the name of the PNG fits. It is opened before the image
    // is made, and ImageIO writes the PNG straight into it.
    NSString *folder = [output stringByDeletingLastPathComponent];
    NSString *temporary = nil;
    int descriptor = -1;
    for (int attempt = 0; (attempt < 8) && (descriptor < 0); attempt++) {
        temporary = [folder stringByAppendingPathComponent:[NSString stringWithFormat:@".texshop-%@.tmp", NSUUID.UUID.UUIDString]];
        descriptor = open(temporary.fileSystemRepresentation, O_CREAT | O_EXCL | O_WRONLY, 0666);
        if ((descriptor < 0) && (errno != EEXIST))
            break;
    }
    if (descriptor < 0) {
        int openError = errno;
        CGImageRelease(image);
        return TSProblem(TSTIFFProblemFailed, input, number, output, nil,
                         [NSString stringWithFormat:NSLocalizedString(@"The PNG file could not be written: %@", @"Convert TIFF"), TSErrorText(openError)]);
    }
    TSWriteTarget target = { descriptor, 0 };
    CGDataConsumerCallbacks callbacks = { TSWriteToDescriptor, NULL };
    CGDataConsumerRef consumer = CGDataConsumerCreate(&target, &callbacks);
    CGImageDestinationRef destination = (consumer != NULL) ? CGImageDestinationCreateWithDataConsumer(consumer, CFSTR("public.png"), 1, NULL) : NULL;
    NSString *makeError = nil;
    if (destination == NULL) {
        makeError = NSLocalizedString(@"The PNG file could not be made.", @"Convert TIFF");
    } else if ((orientation >= 2) && (orientation <= 8)) {
        CGImageRef turned = TSOrientedImage(image, orientation);
        if (turned == NULL) {
            makeError = NSLocalizedString(@"The image could not be converted.", @"Convert TIFF");
        } else {
            NSMutableDictionary *pngProperties = [NSMutableDictionary dictionary];
            id dpiWidth = properties[(NSString *)kCGImagePropertyDPIWidth], dpiHeight = properties[(NSString *)kCGImagePropertyDPIHeight];
            if (orientation >= 5) {
                id swap = dpiWidth;
                dpiWidth = dpiHeight;
                dpiHeight = swap;
            }
            if (dpiWidth != nil)
                pngProperties[(NSString *)kCGImagePropertyDPIWidth] = dpiWidth;
            if (dpiHeight != nil)
                pngProperties[(NSString *)kCGImagePropertyDPIHeight] = dpiHeight;
            CGImageDestinationAddImage(destination, turned, (__bridge CFDictionaryRef)pngProperties);
            CGImageRelease(turned);
        }
    } else {
        CGImageDestinationAddImageFromSource(destination, source, page, NULL);
    }
    CGImageRelease(image);
    BOOL finished = (makeError == nil) && CGImageDestinationFinalize(destination);
    if (destination != NULL)
        CFRelease(destination);
    if (consumer != NULL)
        CGDataConsumerRelease(consumer);
    int writeError = target.error;
    if ((makeError == nil) && !finished && (writeError == 0))
        makeError = NSLocalizedString(@"The PNG file could not be made.", @"Convert TIFF");
    struct stat temporaryInfo;
    if ((makeError == nil) && (writeError == 0) && (fstat(descriptor, &temporaryInfo) != 0))
        writeError = errno;
    if ((close(descriptor) != 0) && (writeError == 0))
        writeError = errno;
    if ((makeError != nil) && (writeError == 0)) {
        unlink(temporary.fileSystemRepresentation);
        return TSProblem(TSTIFFProblemFailed, input, number, output, nil, makeError);
    }
    if (writeError != 0) {
        unlink(temporary.fileSystemRepresentation);
        return TSProblem(TSTIFFProblemFailed, input, number, output, nil,
                         [NSString stringWithFormat:NSLocalizedString(@"The PNG file could not be written: %@", @"Convert TIFF"), TSErrorText(writeError)]);
    }

    if (TSStageHook != nil)
        TSStageHook(TSTIFFStageBeforeChecking, output);
    TSTIFFProblem *refusal = [self refusalToReplace:output input:input page:number selection:selection starts:starts reads:reads written:written];
    if (refusal == nil && rename(temporary.fileSystemRepresentation, output.fileSystemRepresentation) != 0)
        refusal = TSProblem(TSTIFFProblemFailed, input, number, output, nil,
                            [NSString stringWithFormat:NSLocalizedString(@"The PNG file could not be written: %@", @"Convert TIFF"), TSErrorText(errno)]);
    if (refusal != nil) {
        unlink(temporary.fileSystemRepresentation);
        return refusal;
    }
    [written add:TSIdentityOfStat(&temporaryInfo) owner:input];
    return nil;
}

// The check right before the PNG is put in place: nothing there, or a regular file that is neither a selected
// TIFF nor a PNG written in this conversion. The names are compared by the file system itself.
+ (nullable TSTIFFProblem *)refusalToReplace:(NSString *)output input:(NSString *)input page:(NSInteger)page selection:(NSArray<NSString *> *)selection
                                      starts:(TSIdentityList *)starts reads:(TSIdentityList *)reads written:(TSIdentityList *)written
{
    struct stat info;
    if (lstat(output.fileSystemRepresentation, &info) != 0) {
        if (errno == ENOENT)
            return nil;
        return TSProblem(TSTIFFProblemFailed, input, page, output, nil, TSErrorText(errno));
    }
    if (!S_ISREG(info.st_mode))
        return TSProblem(TSTIFFProblemFailed, input, page, output, nil,
                         NSLocalizedString(@"Something that is not a regular file has the name of the PNG file.", @"Convert TIFF: a folder or a link has the name of the PNG"));
    TSFileIdentity existing = TSIdentityOfStat(&info);
    NSString *protectedInput = [starts ownerOf:existing] ?: [reads ownerOf:existing];
    if (protectedInput == nil) {
        for (NSString *selected in selection) {
            struct stat now;
            if (stat(selected.fileSystemRepresentation, &now) == 0) {
                TSFileIdentity current = TSIdentityOfStat(&now);
                if ((current.device == existing.device) && (current.inode == existing.inode)) {
                    protectedInput = selected;
                    break;
                }
            } else if (errno != ENOENT) {
                // The PNG cannot be shown not to be this TIFF: the existing file is kept.
                return TSProblem(TSTIFFProblemUnverifiable, input, page, output, selected, TSErrorText(errno));
            }
        }
    }
    if (protectedInput != nil)
        return TSProblem(TSTIFFProblemInputProtected, input, page, output, protectedInput,
                         NSLocalizedString(@"It would replace a selected TIFF file.", @"Convert TIFF"));
    NSString *earlier = [written ownerOf:existing];
    if (earlier != nil)
        return TSProblem(TSTIFFProblemAlreadyWritten, input, page, output, earlier,
                         NSLocalizedString(@"A PNG file of the same name was already made in this conversion.", @"Convert TIFF"));
    return nil;
}

+ (nullable NSString *)reportForProblems:(NSArray<TSTIFFProblem *> *)problems
{
    if (problems.count == 0)
        return nil;
    NSMutableArray<NSString *> *lines = [NSMutableArray array];
    for (TSTIFFProblem *problem in problems) {
        NSString *file = problem.input.stringByAbbreviatingWithTildeInPath;
        NSString *where = (problem.page == NSNotFound) ? file
            : [NSString stringWithFormat:NSLocalizedString(@"%@, page %ld", @"Convert TIFF: a file and a page number from 1"), file, (long)problem.page + 1];
        NSMutableString *line = [NSMutableString stringWithString:where];
        if (problem.output != nil)
            [line appendFormat:@" → %@", problem.output.lastPathComponent];
        [line appendFormat:@": %@", problem.reason];
        switch (problem.kind) {
            case TSTIFFProblemInputProtected:
            case TSTIFFProblemAlreadyWritten:
                [line appendFormat:@" (%@)", problem.otherInput.stringByAbbreviatingWithTildeInPath ?: @""];
                break;
            case TSTIFFProblemUnverifiable:
                [line setString:[NSString stringWithFormat:@"%@ → %@: %@", where, problem.output.lastPathComponent ?: @"",
                                 [NSString stringWithFormat:NSLocalizedString(@"%@ could not be checked: %@", @"Convert TIFF: a selected TIFF could not be checked, and the error"),
                                  problem.otherInput.stringByAbbreviatingWithTildeInPath ?: @"", problem.reason]]];
                break;
            case TSTIFFProblemFailed:
                break;
        }
        [lines addObject:line];
    }
    return [lines componentsJoinedByString:@"\n"];
}

@end
