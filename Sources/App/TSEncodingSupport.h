/*
 * TeXShop - TeX editor for Mac OS
 * Copyright (C) 2000-2005 Richard Koch
 *
 * This program is free software; you can redistribute it and/or modify
 * it under the terms of the GNU General Public License as published by
 * the Free Software Foundation; either version 2 of the License, or
 * (at your option) any later version.
 *
 * This program is distributed in the hope that it will be useful,
 * but WITHOUT ANY WARRANTY; without even the implied warranty of
 * MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
 * GNU General Public License for more details.
 *
 * You should have received a copy of the GNU General Public License
 * along with this program; if not, write to the Free Software
 * Foundation, Inc., 51 Franklin St, Fifth Floor, Boston, MA  02110-1301  USA
 *
 * $Id: TSEncodingSupport.h 138 2006-05-21 12:17:27Z fingolfin $
 *
 * Created by Mitsuhiro Shishikura on Fri Dec 13 2002.
 *
 */

#import <Cocoa/Cocoa.h>

typedef NS_ENUM(NSInteger, TSByteOrderMark) {
	TSNoByteOrderMark = 0,
	TSUTF8ByteOrderMark,
	TSUTF16BigEndianByteOrderMark,
	TSUTF16LittleEndianByteOrderMark
};

@interface TSEncodingSupport : NSObject {
  
}

@property (retain)  NSArray *availableEncodingsNames;
@property (retain)  NSArray *availableTexworksEncodingNames;
@property NSInteger defaultEncodingNumber;


+ (id)sharedInstance;

- (void)setupForEncoding;
- (void)encodingChanged: (NSNotification *)note;

// New encoding API: Uses NSStringEncoding for the menu tags
- (NSStringEncoding)defaultEncoding;
- (NSStringEncoding)stringEncodingForKey: (NSString *)key;
- (BOOL)knowsEncodingKey: (NSString *)key;
// What stringEncodingForKey: gives, without its alert: known is NO when the name is unknown and the default (UTF-8) is given.
- (NSStringEncoding)encodingForKey: (NSString *)key known: (BOOL *)known;
- (BOOL)listsEncoding: (NSStringEncoding)encoding;
// The name the encoding menus show for encoding; the system's name, with no alert, for one not in them.
- (NSString *)menuNameForStringEncoding: (NSStringEncoding)encoding;
- (NSString *)keyForStringEncoding: (NSStringEncoding)encoding;
- (NSString *)localizedNameForKey: (NSString *)key;
- (NSString *)localizedNameForStringEncoding: (NSStringEncoding)encoding;

// Add a (localized) list of available encodings to the given menu. The tag of each menu item
// will equal the corresponding NSStringEncoding.
- (void)addEncodingsToMenu:(NSMenu *)menu withTarget:(id)aTarget action:(SEL)anAction;
// The same items, with no target or action, in groups by kind separated by separators.
- (void)addGroupedEncodingsToMenu:(NSMenu *)menu;

// Choose the encoding of a file that has no encoding magic comment: a byte order mark,
// 7-bit text, an encoding recorded by another application, UTF-8, the preferred encoding,
// then the encodings of the user's languages. Only encodings in TeXShop's list are chosen.
- (NSStringEncoding)detectedEncodingForData:(NSData *)data fileURL:(NSURL *)url preferredEncoding:(NSStringEncoding)preferred;

// A byte order mark found at the start of a file, and the data of a text with the same mark.
+ (TSByteOrderMark)byteOrderMarkOfData:(NSData *)data;
- (NSData *)dataForText:(NSString *)text encoding:(NSStringEncoding)encoding byteOrderMark:(TSByteOrderMark)mark;
- (NSString *)textForEditing:(NSString *)text encoding:(NSStringEncoding)encoding;
// The text as -dataForText:encoding:byteOrderMark: writes it, before it is turned into bytes.
- (NSString *)textForSaving:(NSString *)text encoding:(NSStringEncoding)encoding;

// A string for showing output or a log that may not be in encoding. Output that is not all in
// the encoding is read line by line: UTF-8, then the encoding, then UTF-8 with the bytes that
// are not UTF-8 replaced by U+FFFD when most of the line is UTF-8, and only otherwise Latin 9.
// A line break that TeX put inside a UTF-8 character is moved to before the character.
+ (NSString *)displayStringForData:(NSData *)data encoding:(NSStringEncoding)encoding;
// The number of bytes at the end of data that start a character the data does not finish,
// with the line break TeX may have put inside it, to be read with the next piece of output.
+ (NSUInteger)lengthOfIncompleteCharacterAtEndOfData:(NSData *)data encoding:(NSStringEncoding)encoding;
// Of those bytes, the ones that are still kept when no more output comes for a while: the start
// of a character, with the line break TeX may have put inside it, but not an unfinished line.
+ (NSUInteger)lengthOfUnfinishedCharacterAtEndOfData:(NSData *)data encoding:(NSStringEncoding)encoding;
// A source file read for finding text in it, in its encoding when the whole file reads in it.
+ (NSString *)stringForSourceData:(NSData *)data encoding:(NSStringEncoding)encoding;


- (BOOL)ptexUtfOutputCheck: (NSString *)dataString withEncoding: (NSStringEncoding)enc;
- (NSData *)ptexUtfOutput: (NSTextView *)dataView withEncoding: (NSStringEncoding)enc;
// The text ptexUtfOutput:withEncoding: writes, before -dataForText:encoding:byteOrderMark: turns it into bytes.
- (NSString *)ptexUtfOutputText: (NSTextView *)dataView;
@end

NSMutableString *filterBackslashToYen(NSString *aString);
NSMutableString *filterYenToBackslash(NSString *aString);

