#!/usr/bin/env python3
"""Validate release-note packaging without signing, networking, or a real app."""
import importlib.util
import plistlib
import sys
from unittest import mock
from pathlib import Path
import tempfile
import unittest
import xml.etree.ElementTree as ET

ROOT = Path(__file__).resolve().parents[1]
spec = importlib.util.spec_from_file_location('release', ROOT / 'Scripts/prepare-sparkle-release.py')
release = importlib.util.module_from_spec(spec)
spec.loader.exec_module(release)


class ReleaseNotesTest(unittest.TestCase):
    def setUp(self):
        self.directory = tempfile.TemporaryDirectory()
        self.addCleanup(self.directory.cleanup)
        self.path = Path(self.directory.name)
        for suffix in ['', '-ja']:
            (self.path / f'6.00{suffix}.md').write_text(
                '# TeXShop 6.00\n\n- TeX & PDF <preview> 日本語\n', encoding='utf-8')

    def test_xml_round_trip_preserves_both_languages_and_old_item(self):
        channel = ET.Element('channel')
        old = ET.SubElement(channel, 'item')
        ET.SubElement(old, 'title').text = 'TeXShop 5.59'
        previous = ET.tostring(old)
        item = ET.Element('item')
        notes = release.load_release_notes('6.00', self.path)
        release.append_release_notes(item, '6.00', notes)
        channel.insert(0, item)
        parsed = ET.fromstring(ET.tostring(channel, encoding='utf-8'))
        descriptions = parsed[0].findall('description')
        self.assertEqual([d.get('{http://www.w3.org/XML/1998/namespace}lang') for d in descriptions], ['en', 'ja'])
        self.assertEqual([d.text for d in descriptions], [text for _, text in notes])
        self.assertTrue(all(d.get(f'{{{release.SPARKLE}}}format') == 'markdown' for d in descriptions))
        self.assertEqual(ET.tostring(parsed[1]), previous)
        self.assertEqual(parsed[0].findtext(f'{{{release.SPARKLE}}}fullReleaseNotesLink'),
                         'https://texshop.app/release-notes.html#v6.00')

    def test_draft_is_rejected(self):
        with (self.path / '6.00-ja.md').open('a') as stream:
            stream.write('\n<!-- release-status: draft -->\n')
        with self.assertRaisesRegex(ValueError, 'Finalize the draft'):
            release.load_release_notes('6.00', self.path)

    def test_missing_translation_is_rejected(self):
        (self.path / '6.00-ja.md').unlink()
        with self.assertRaisesRegex(ValueError, 'Missing ja'):
            release.load_release_notes('6.00', self.path)

    def test_wrong_version_is_rejected(self):
        (self.path / '6.00.md').write_text('# TeXShop 5.59\n\n- Old notes\n')
        with self.assertRaisesRegex(ValueError, 'wrong version'):
            release.load_release_notes('6.00', self.path)


class PrereleaseTest(unittest.TestCase):
    def item(self, channel, short, prerelease):
        item = ET.SubElement(channel, 'item')
        ET.SubElement(item, f'{{{release.SPARKLE}}}shortVersionString').text = short
        if prerelease:
            ET.SubElement(item, f'{{{release.SPARKLE}}}channel').text = 'prerelease'
        return item

    def shorts(self, channel):
        return [i.findtext(f'{{{release.SPARKLE}}}shortVersionString') for i in channel.findall('item')]

    def test_identity_of_a_beta(self):
        # The tag and the archive come from the display version; CFBundleVersion is the build number.
        self.assertEqual(release.prerelease_identity({'CFBundleShortVersionString': '6.00 beta-1', 'CFBundleVersion': '1512'}),
                         ('v.6.00-beta.1', 'TeXShop-6.00-beta.1.zip'))
        self.assertEqual(release.prerelease_identity({'CFBundleShortVersionString': '5.60 beta-11', 'CFBundleVersion': '1400'}),
                         ('v.5.60-beta.11', 'TeXShop-5.60-beta.11.zip'))
        for short in ['6.00', '6.00b1', '6.00 beta', 'beta-1', '6.00 RC', '6.00 RC0', '6.00 rc1', '6.00 RC-1', '6.00rc1']:
            with self.assertRaisesRegex(ValueError, 'Expected a beta or a release candidate'):
                release.prerelease_identity({'CFBundleShortVersionString': short, 'CFBundleVersion': '1512'})

    def test_identity_of_a_release_candidate(self):
        self.assertEqual(release.prerelease_identity({'CFBundleShortVersionString': '6.00 RC1', 'CFBundleVersion': '2420'}),
                         ('v.6.00-rc.1', 'TeXShop-6.00-rc.1.zip'))
        self.assertEqual(release.prerelease_identity({'CFBundleShortVersionString': '6.00 RC12', 'CFBundleVersion': '2500'}),
                         ('v.6.00-rc.12', 'TeXShop-6.00-rc.12.zip'))

    def test_archive_is_named_after_the_tag(self):
        # The archive is the tag without its leading "v.", for a release, a beta and a release candidate alike.
        for tag in ['v.6.01', 'v.6.01.1', 'v.6.01-beta.3', 'v.6.01-beta.10', 'v.6.01-rc.1']:
            self.assertEqual(release.archive_name_for_tag(tag), 'TeXShop-' + tag[2:] + '.zip')
        with self.assertRaisesRegex(ValueError, 'starts with'):
            release.archive_name_for_tag('6.01')

    def test_build_number_is_digits_only(self):
        self.assertEqual(release.build_number({'CFBundleVersion': '1512'}), '1512')
        for build in ['5.59', '5.60b10', '6.00b1', '1512a', '1.512', '0', '01', '', ' 1512']:
            with self.assertRaisesRegex(ValueError, 'numeric build number'):
                release.build_number({'CFBundleVersion': build})

    def test_build_number_must_be_newer_than_the_feed(self):
        channel = ET.Element('channel')
        for build in ['5.59', '5.60b10', '1512']:
            item = ET.SubElement(channel, 'item')
            ET.SubElement(item, f'{{{release.SPARKLE}}}version').text = build
        release.check_newer_than_feed('1513', channel)
        release.check_newer_than_feed('1512', channel)  # the same build is refused later unless it is replaced
        with self.assertRaisesRegex(ValueError, 'older than build 1512'):
            release.check_newer_than_feed('1511', channel)

    def test_a_beta_replaces_the_previous_beta_only(self):
        channel = ET.Element('channel')
        self.item(channel, '5.60 beta-10', True)
        self.item(channel, '5.59', False)
        release.retire_prereleases(channel, '5.60 beta-11', True)
        self.assertEqual(self.shorts(channel), ['5.59'])

    def test_a_release_retires_its_own_betas(self):
        channel = ET.Element('channel')
        self.item(channel, '5.61 beta-1', True)
        self.item(channel, '5.60 beta-11', True)
        self.item(channel, '5.59', False)
        release.retire_prereleases(channel, '5.60', False)
        self.assertEqual(self.shorts(channel), ['5.61 beta-1', '5.59'])

    def test_a_release_candidate_replaces_a_beta_and_a_release_retires_it(self):
        channel = ET.Element('channel')
        self.item(channel, '6.00 beta-9', True)
        self.item(channel, '5.59', False)
        release.retire_prereleases(channel, '6.00 RC1', True)
        self.assertEqual(self.shorts(channel), ['5.59'])
        channel = ET.Element('channel')
        self.item(channel, '6.01 beta-1', True)
        self.item(channel, '6.00 RC2', True)
        self.item(channel, '5.59', False)
        release.retire_prereleases(channel, '6.00', False)
        self.assertEqual(self.shorts(channel), ['6.01 beta-1', '5.59'])

    def test_prerelease_item_carries_the_channel_and_notes(self):
        item = ET.Element('item')
        release.append_prerelease(item, [('en', '## Changes since Beta 10')], 'v.5.60-beta.11')
        parsed = ET.fromstring(ET.tostring(item, encoding='utf-8'))
        self.assertEqual(parsed.findtext(f'{{{release.SPARKLE}}}channel'), 'prerelease')
        self.assertEqual(parsed.findtext('description'), '## Changes since Beta 10')
        self.assertEqual(parsed.findtext(f'{{{release.SPARKLE}}}fullReleaseNotesLink'),
                         'https://github.com/TeXShopProject/TeXShop/releases/tag/v.5.60-beta.11')

    def test_channel_matches_the_application(self):
        source = (ROOT / 'Sources/App/TSSparkleController.m').read_text(encoding='utf-8')
        self.assertIn(f'TSSparklePrereleaseChannel = @"{release.PRERELEASE_CHANNEL}";', source)


class MainFeedTest(unittest.TestCase):
    """Run main() end to end with the signing, notarization and archive tools replaced."""

    def prepare(self, short, build, feed_build='5.59'):
        self.root = Path(self.enterContext(tempfile.TemporaryDirectory()))
        (self.root / 'website').mkdir()
        (self.root / 'website/appcast.xml').write_text(
            '<?xml version="1.0" encoding="utf-8"?><rss xmlns:sparkle="%s" version="2.0"><channel>'
            '<item><title>TeXShop 5.59</title><sparkle:version>%s</sparkle:version>'
            '<sparkle:shortVersionString>5.59</sparkle:shortVersionString></item></channel></rss>' % (release.SPARKLE, feed_build),
            encoding='utf-8')
        notes = self.root / 'Documentation/Releases'
        notes.mkdir(parents=True)
        for suffix in ['', '-ja']:
            (notes / f'5.60{suffix}.md').write_text('# TeXShop 5.60\n\n- Notes\n', encoding='utf-8')
        (self.root / 'beta.md').write_text('## Changes since Beta 10\n', encoding='utf-8')
        app = self.root / 'TeXShop.app/Contents'
        app.mkdir(parents=True)
        (app / 'Info.plist').write_bytes(plistlib.dumps({
            'CFBundleShortVersionString': short, 'CFBundleVersion': build, 'LSMinimumSystemVersion': '14.6',
            'SUFeedURL': release.FEED, 'SUPublicEDKey': release.KEY}))
        return self.root / 'TeXShop.app'

    def fake_run(self, *args):
        tool = Path(str(args[0])).name
        if tool == 'generate_keys':
            return release.KEY
        if tool == 'ditto':
            Path(str(args[-1])).write_bytes(b'archive')
        if tool == 'sign_update' and '-p' in args:
            return 'TEST_SIGNATURE_NOT_FOR_PUBLICATION'
        return ''

    def feed(self, short, build, *options, feed_build='5.59'):
        app = self.prepare(short, build, feed_build)
        options = [str(self.root / 'beta.md') if option == 'BETA_NOTES' else option for option in options]
        out = self.root / 'staging'
        with mock.patch.object(release, 'ROOT', self.root), mock.patch.object(release, 'run', self.fake_run), \
                mock.patch.object(sys, 'argv', ['prepare', str(app), str(out), '--tools', '/nonexistent', *options]), \
                mock.patch('builtins.print'):
            release.main()
        return ET.parse(out / 'appcast.xml').getroot().find('channel').find('item')

    def test_release_urls_use_the_release_tag(self):
        item = self.feed('5.60', '1700')
        self.assertEqual(item.find('enclosure').get('url'),
                         'https://github.com/TeXShopProject/TeXShop/releases/download/v.5.60/TeXShop-5.60.zip')
        self.assertIsNone(item.find(f'{{{release.SPARKLE}}}channel'))
        self.assertEqual(item.findtext(f'{{{release.SPARKLE}}}version'), '1700')
        self.assertEqual(item.findtext(f'{{{release.SPARKLE}}}shortVersionString'), '5.60')

    def test_beta_urls_use_the_beta_tag(self):
        item = self.feed('6.00 beta-1', '1512', '--prerelease', 'BETA_NOTES')
        self.assertEqual(item.find('enclosure').get('url'),
                         'https://github.com/TeXShopProject/TeXShop/releases/download/v.6.00-beta.1/TeXShop-6.00-beta.1.zip')
        self.assertEqual(item.findtext(f'{{{release.SPARKLE}}}fullReleaseNotesLink'),
                         'https://github.com/TeXShopProject/TeXShop/releases/tag/v.6.00-beta.1')
        self.assertEqual(item.findtext(f'{{{release.SPARKLE}}}channel'), 'prerelease')
        self.assertEqual(item.findtext('description'), '## Changes since Beta 10')
        # Sparkle compares sparkle:version with the build number; the display version is shown.
        self.assertEqual(item.findtext(f'{{{release.SPARKLE}}}version'), '1512')
        self.assertEqual(item.findtext(f'{{{release.SPARKLE}}}shortVersionString'), '6.00 beta-1')
        self.assertEqual(item.findtext('title'), 'TeXShop 6.00 beta-1')

    def test_a_build_without_a_build_number_is_refused(self):
        for short, build, options in [('6.00 beta-1', '6.00b1', ['--prerelease', 'BETA_NOTES']), ('5.60', '5.60', [])]:
            with self.assertRaisesRegex(SystemExit, 'numeric build number'):
                self.feed(short, build, *options)
            self.assertFalse((self.root / 'staging').exists(), 'Nothing is staged')

    def test_an_older_build_is_refused(self):
        with self.assertRaisesRegex(SystemExit, 'older than build 1600'):
            self.feed('6.00 beta-1', '1512', '--prerelease', 'BETA_NOTES', feed_build='1600')
        self.assertFalse((self.root / 'staging').exists(), 'Nothing is staged')


if __name__ == '__main__':
    unittest.main()
