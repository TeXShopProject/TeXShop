//
//  TSConsoleContents.h
//  TeXShop
//
//  The output of the console and its errors, as they are kept for the next launch (#71).
//

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// The end of the output that is kept, in UTF-16 units.
FOUNDATION_EXPORT NSUInteger const TSConsoleContentsLimit;

/// An error Goto Error goes to.
@interface TSConsoleError : NSObject
@property (nonatomic, readonly) NSInteger line;
@property (nonatomic, readonly, copy, nullable) NSString *path;
@property (nonatomic, readonly, copy, nullable) NSString *text;
- (instancetype)initWithLine:(NSInteger)line path:(nullable NSString *)path text:(nullable NSString *)text NS_DESIGNATED_INITIALIZER;
- (instancetype)init NS_UNAVAILABLE;
@end

@interface TSConsoleContents : NSObject
@property (nonatomic, readonly, copy) NSString *output;
@property (nonatomic, readonly, copy) NSArray<TSConsoleError *> *errors;
/// Keeps at most the last TSConsoleContentsLimit units of output, without the rest of a character cut in two.
/// It is converted here, once, however often macOS then keeps the state.
- (instancetype)initWithOutput:(NSString *)output errors:(NSArray<TSConsoleError *> *)errors NS_DESIGNATED_INITIALIZER;
- (instancetype)init NS_UNAVAILABLE;
/// What was kept; nil when nothing was, or when it is not what encodeWithStateCoder: wrote.
+ (nullable instancetype)contentsWithStateCoder:(NSCoder *)coder;
- (void)encodeWithStateCoder:(NSCoder *)coder;
@end

/// The file of a document whose window macOS keeps, found again also after it was moved or renamed.
FOUNDATION_EXPORT void TSEncodeRestorationFileURL(NSURL *_Nullable url, NSCoder *coder);
FOUNDATION_EXPORT NSURL *_Nullable TSDecodeRestorationFileURL(NSCoder *coder);

NS_ASSUME_NONNULL_END
