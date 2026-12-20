// SPDX-License-Identifier: GPL-2.0-or-later
#pragma once
#import <Cocoa/Cocoa.h>
#import <CoreText/CoreText.h>

NS_ASSUME_NONNULL_BEGIN

// SF Mono in the Font panel. The default source font, the monospaced system font, is SF Mono, but the Font panel does
// not list it (TSFontSupport.h), so once another font is chosen only Restore Default gives it back. Terminal comes
// with SF Mono as ordinary fonts. When TeXShop starts, before anything reads the saved source font, it registers
// those fonts for its own process only: the Font panel then lists SF Mono, and a source font saved from it can be
// used at the next start. Nothing is copied or written, and the registration ends when TeXShop quits. Where the fonts
// are is not documented, so this is checked on each update of macOS (Documentation/macOS-resources.md); without them
// nothing is registered, and a saved SF Mono of the panel gives the default font, as any font that cannot be used.

// The folder of the fonts of Terminal.
static NSString * const TSTerminalFontsFolder = @"/System/Applications/Utilities/Terminal.app/Contents/Resources/Fonts";

// The family of the fonts registered.
static NSString * const TSTerminalSFMonoFamily = @"SF Mono";

// What TSRegisterTerminalSFMono did.
typedef NS_ENUM(NSInteger, TSTerminalSFMonoRegistration) {
    TSTerminalSFMonoAlreadyAvailable, // a font family named SF Mono can already be used (one the user installed)
    TSTerminalSFMonoNoFonts,          // the folder has no SF Mono fonts, or is missing
    TSTerminalSFMonoRegistered,       // the fonts were registered for this process
    TSTerminalSFMonoFailed,           // no font could be registered
};

// The SF Mono fonts in `folder`, by name: its files SF-Mono-*.otf. Terminal of macOS 26 and later also has the
// variable fonts of its own family SF Mono Terminal (SFMono-Terminal.ttf), which are not these.
static inline NSArray<NSURL *> *TSTerminalSFMonoFontURLs(NSString *folder)
{
    NSArray<NSString *> *names = [[NSFileManager defaultManager] contentsOfDirectoryAtPath:folder error:NULL] ?: @[];
    NSMutableArray<NSURL *> *urls = [NSMutableArray array];
    for (NSString *name in [names sortedArrayUsingSelector:@selector(compare:)])
        if ([name hasPrefix:@"SF-Mono-"] && [name.pathExtension.lowercaseString isEqualToString:@"otf"])
            [urls addObject:[NSURL fileURLWithPath:[folder stringByAppendingPathComponent:name] isDirectory:NO]];
    return urls;
}

// Registers the SF Mono fonts of `folder` for this process only, unless `families` (the font families that can be
// used) already has SF Mono.
static inline TSTerminalSFMonoRegistration TSRegisterTerminalSFMonoFrom(NSString *folder, NSArray<NSString *> *families)
{
    if ([families containsObject:TSTerminalSFMonoFamily]) return TSTerminalSFMonoAlreadyAvailable;
    NSArray<NSURL *> *urls = TSTerminalSFMonoFontURLs(folder);
    if (urls.count == 0) return TSTerminalSFMonoNoFonts;
    // On macOS 14 to 27 the handler is called, with done, before the function returns; TeXShop does not depend on what
    // this returns. One error may stand for several files, which it lists.
    __block NSUInteger failed = 0;
    CTFontManagerRegisterFontURLs((__bridge CFArrayRef)urls, kCTFontManagerScopeProcess, true, ^bool(CFArrayRef errors, bool done) {
        for (NSError *error in (__bridge NSArray *)errors) {
            id failedURLs = error.userInfo[(__bridge NSString *)kCTFontManagerErrorFontURLsKey];
            failed += [failedURLs isKindOfClass:NSArray.class] ? MAX([(NSArray *)failedURLs count], 1u) : 1;
        }
        return true;
    });
    return failed < urls.count ? TSTerminalSFMonoRegistered : TSTerminalSFMonoFailed;
}

// Registers the SF Mono fonts of Terminal for this process, unless SF Mono can already be used.
static inline TSTerminalSFMonoRegistration TSRegisterTerminalSFMono(void)
{
    NSArray<NSString *> *families = CFBridgingRelease(CTFontManagerCopyAvailableFontFamilyNames()) ?: @[];
    return TSRegisterTerminalSFMonoFrom(TSTerminalFontsFolder, families);
}

NS_ASSUME_NONNULL_END
