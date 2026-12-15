// What the compiled LaTeX panels of the localizations say about their buttons, for the catalog of the buttons
// (make-latexpanel-catalog.py): for each matrix of buttons its rows, columns, cell size and the tags of its cells in
// rows from the top left, the title of each cell, and the title of the page the matrix is on; a matrix a panel lacks is left out. Loaded offscreen with a stand-in owner, without the panel's
// controller, so that the catalog does not depend on the code that reads it.
// Usage: LaTeXPanelNibFacts <language>|<nib> ... ; prints JSON.
#import <Cocoa/Cocoa.h>

@interface TSNibFactsOwner : NSObject
@property (strong) id environbuttonmatrix, functionsbuttonmatrix, greekbuttonmatrix, intlbuttonmatrix, mathbuttonmatrix,
	symbolsbuttonmatrix, arrowsbuttonmatrix, typefacebuttonmatrix, custombuttonmatrix, window;
@end

@implementation TSNibFactsOwner
- (void)setValue:(id)value forUndefinedKey:(NSString *)key {}
@end

int main(int argc, char **argv)
{
	@autoreleasepool {
		[NSApplication sharedApplication];
		NSDictionary<NSString *, NSString *> *outlets = @{@"Math": @"mathbuttonmatrix", @"Symbols": @"symbolsbuttonmatrix",
			@"Greek": @"greekbuttonmatrix", @"ArrowsLogic": @"arrowsbuttonmatrix", @"International": @"intlbuttonmatrix", @"Functions": @"functionsbuttonmatrix",
			@"Environments": @"environbuttonmatrix", @"Typeface": @"typefacebuttonmatrix", @"Customized": @"custombuttonmatrix"};
		NSMutableDictionary *result = [NSMutableDictionary dictionary];
		for (int i = 1; i < argc; i++) {
			NSArray<NSString *> *parts = [@(argv[i]) componentsSeparatedByString:@"|"];
			NSData *data = [NSData dataWithContentsOfFile:parts[1]];
			NSNib *nib = data ? [[NSNib alloc] initWithNibData:data bundle:nil] : nil;
			TSNibFactsOwner *owner = [[TSNibFactsOwner alloc] init];
			NSArray *objects = nil;
			if (nib == nil || ![nib instantiateWithOwner:owner topLevelObjects:&objects]) {
				fprintf(stderr, "cannot load %s\n", argv[i]);
				return 1;
			}
			NSMutableArray<NSTabView *> *pages = [NSMutableArray array];
			NSView *content = [[owner valueForKey:@"window"] contentView];
			for (NSView *view in [content subviews])
				if ([view isKindOfClass:[NSTabView class]])
					[pages addObject:(NSTabView *)view];
			NSMutableDictionary *groups = [NSMutableDictionary dictionary];
			for (NSString *group in outlets) {
				NSMatrix *matrix = [owner valueForKey:outlets[group]];
				// A page the compiled panels do not have yet (Arrows & Logic) is left out.
				if (matrix == nil)
					continue;
				NSMutableArray *tags = [NSMutableArray array];
				NSMutableDictionary *titles = [NSMutableDictionary dictionary];
				for (NSInteger row = 0; row < [matrix numberOfRows]; row++)
					for (NSInteger column = 0; column < [matrix numberOfColumns]; column++) {
						NSCell *cell = [matrix cellAtRow:row column:column];
						[tags addObject:@([cell tag])];
						titles[[@([cell tag]) stringValue]] = [cell title] ?: @"";
					}
				NSString *page = @"";
				for (NSTabView *tabs in pages)
					for (NSTabViewItem *item in [tabs tabViewItems])
						if ([item view] != nil && [matrix isDescendantOf:[item view]])
							page = [item label];
				groups[group] = @{@"PageTitle": page, @"Rows": @([matrix numberOfRows]), @"Columns": @([matrix numberOfColumns]),
								  @"CellWidth": @([matrix cellSize].width), @"CellHeight": @([matrix cellSize].height),
								  @"Tags": tags, @"Titles": titles};
			}
			result[parts[0]] = groups;
		}
		NSData *json = [NSJSONSerialization dataWithJSONObject:result options:NSJSONWritingSortedKeys error:NULL];
		fwrite([json bytes], 1, [json length], stdout);
	}
	return 0;
}
