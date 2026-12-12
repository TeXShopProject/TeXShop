// SPDX-License-Identifier: GPL-2.0-or-later
#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Whether this launch replaces the whole settings domain with the factory defaults (TSAppDelegate,
/// -[TSPreferences registerFactoryDefaults]): TSHasBeenUsed is not true or TetexBinPath is missing. The one place that
/// decides who is a new user; the migrations of earlier users run only where it says NO.
FOUNDATION_EXPORT BOOL TSPreferencesNeedFactoryReset(NSUserDefaults *defaults);

/// After a reset to the factory settings: a source font that was saved before (`savedSettings`, the persistent domain
/// read before anything was written) is written back, with its attributes and SaveDocumentFont, so that the source
/// keeps the font it had. Only values of the kinds the settings write are taken.
FOUNDATION_EXPORT void TSPreferencesKeepDocumentFont(NSUserDefaults *defaults, NSDictionary<NSString *, id> *savedSettings);

/// For a user whose settings were kept (TSPreferencesNeedFactoryReset said NO): `savedSettings` is the persistent
/// domain read before anything was written. At every launch, a TeX path of /usr/texbin becomes /Library/TeX/texbin, and
/// an empty kpsewhich command or HTML home page is removed, so that its default applies, and the retired
/// AutoReloadExternalPDF is removed, turning PdfRefresh off where it was NO and no later
/// version had been used. Once, at the first launch of 6.00, every earlier user moves to the
/// Advanced Find panel, whatever find method they had or if they never chose one. Those who came from the OgreKit
/// Find Panel write replacements the OgreKit way (`\1`), unless they already chose a way in the Advanced Find panel.
/// FindMethodSwitchedToAdvancedFind marks the switch as done, so a method chosen afterwards stays; the factory
/// defaults carry the mark, so new users and a reset to the factory settings never switch.
/// Once as well, TSPreferencesMoveApplePersistence. A user whose settings have no value for the highlight of what
/// matched braces enclose (on for new users since 6.00) has it written off, as before.
FOUNDATION_EXPORT void TSPreferencesMigrateEarlierUser(NSUserDefaults *defaults, NSDictionary<NSString *, id> *savedSettings);

/// Once: the hidden setting ApplePersistence, a key of AppKit that earlier versions told users to write, is copied to
/// TeXShop's own RestoreWindows, unless that is already set. The value in `savedSettings` (TeXShop's settings as they
/// were) comes first, else the one written for every application. ApplePersistence NO is then removed from TeXShop's
/// settings, where AppKit would still keep no window whatever RestoreWindows says; YES stays, so that it still hides a
/// NO written for every application. ApplePersistenceMovedToRestoreWindows in `savedSettings` marks the move as done.
/// For a new user or a reset to the factory settings it runs with no saved settings, so that only the value written
/// for every application counts.
FOUNDATION_EXPORT void TSPreferencesMoveApplePersistence(NSUserDefaults *defaults, NSDictionary<NSString *, id> *savedSettings);

NS_ASSUME_NONNULL_END
