#import "NSText-Extras.h"
#import "TSFontSupport.h"

@implementation NSText (Extras)
// Only a font of the Font panel, or the monospaced system font (the default source font, which the panel does not
// list), is given to the text; for any other the text keeps the font it has.
- (void)setFontSafely:(NSFont *)aFont;
{
    if (TSFontIsUsableForText(aFont))
        [self setFont:aFont];
}
@end
