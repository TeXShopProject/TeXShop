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
 * $Id: main.m 108 2006-02-10 13:50:25Z fingolfin $
 *
 */

#import <AppKit/AppKit.h>
#import "TSTestLaunchGuard.h"
#import "TSTerminalSFMono.h"

int main(int argc, const char *argv[]) {

	TSTestLaunchGuard();
	// Before anything reads the saved source font, so that SF Mono chosen in the Font panel can be used.
	@autoreleasepool {
		TSRegisterTerminalSFMono();
	}
	return NSApplicationMain(argc, argv);
}


