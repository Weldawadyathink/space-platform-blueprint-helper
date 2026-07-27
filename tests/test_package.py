#!/usr/bin/env python3

from importlib.util import module_from_spec, spec_from_file_location
from pathlib import Path
import unittest


PACKAGE_SCRIPT = Path(__file__).resolve().parents[1] / "scripts" / "package.py"
SPEC = spec_from_file_location("package_script", PACKAGE_SCRIPT)
assert SPEC is not None and SPEC.loader is not None
package_script = module_from_spec(SPEC)
SPEC.loader.exec_module(package_script)


SEPARATOR = b"-" * 99


def changelog(*blocks: bytes) -> bytes:
    return b"".join(SEPARATOR + b"\n" + block for block in blocks)


class ChangelogFormatTest(unittest.TestCase):
    """The rules under test are the in-game parser's, not the Mod Portal's.

    https://lua-api.factorio.com/latest/auxiliary/changelog-format.html
    """

    def assert_rejected(self, pattern: str, *blocks: bytes) -> None:
        with self.assertRaisesRegex(package_script.PackageError, pattern):
            package_script.parse_changelog(changelog(*blocks))

    def test_parses_versions_newest_first(self) -> None:
        data = changelog(
            b"Version: 1.2.3\nDate: 25. 07. 2026\n  Changes:\n    - A change.\n",
            b"Version: 1.2.2\n  Bugfixes:\n    - A fix.\n",
        )

        self.assertEqual(package_script.parse_changelog(data), ["1.2.3", "1.2.2"])
        self.assertEqual(package_script.newest_changelog_version(data), "1.2.3")

    def test_accepts_optional_date_multiple_categories_and_continuations(self) -> None:
        data = changelog(
            b"Version: 1.0.0\n"
            b"  Features:\n"
            b"    - A feature.\n"
            b"    - A long entry\n"
            b"      continued on the next line.\n"
            b"  Bugfixes:\n"
            b"    - A fix.\n"
        )

        self.assertEqual(package_script.parse_changelog(data), ["1.0.0"])

    def test_accepts_custom_category_names(self) -> None:
        # The format states there are no restrictions on the category itself, so a category
        # outside the set the game's GUI knows about must still validate.
        data = changelog(b"Version: 1.0.0\n  Space Platforms:\n    - A change.\n")

        self.assertEqual(package_script.parse_changelog(data), ["1.0.0"])

    def test_accepts_blank_lines_between_entries(self) -> None:
        data = changelog(b"Version: 1.0.0\n\n  Changes:\n\n    - A change.\n\n")

        self.assertEqual(package_script.parse_changelog(data), ["1.0.0"])

    def test_accepts_crlf_line_endings(self) -> None:
        data = changelog(b"Version: 1.2.3\r\n  Changes:\r\n    - A change.\r\n")

        self.assertEqual(package_script.newest_changelog_version(data), "1.2.3")

    def test_rejects_prose_body_line_without_a_category(self) -> None:
        # The regression that shipped in 1.0.0: two spaces makes this a category line, and
        # the format requires a category to end with a colon.
        self.assert_rejected(
            "invalid changelog formatting at line 3",
            b"Version: 1.0.0\n  Ready for release to mod portal\n",
        )

    def test_rejects_markdown_headings(self) -> None:
        self.assert_rejected(
            "must be exactly 'Version: X.Y.Z'", b"## Version: 2.0.0\n  Changes:\n    - A change.\n"
        )

    def test_rejects_file_not_starting_with_a_separator(self) -> None:
        with self.assertRaisesRegex(package_script.PackageError, "line 1 must be exactly 99 dashes"):
            package_script.parse_changelog(b"Version: 1.0.0\n  Changes:\n    - A change.\n")

    def test_rejects_version_without_a_preceding_separator(self) -> None:
        self.assert_rejected(
            "must follow a 99-dash separator",
            b"Version: 1.0.0\n  Changes:\n    - A change.\nVersion: 0.9.0\n",
        )

    def test_rejects_empty_line_after_separator(self) -> None:
        self.assert_rejected("must be a version, not an empty line", b"\nVersion: 1.0.0\n")

    def test_rejects_category_without_entries(self) -> None:
        self.assert_rejected(
            "category at line 3 has no entries",
            b"Version: 1.0.0\n  Changes:\n  Bugfixes:\n    - A fix.\n",
        )

    def test_rejects_version_without_entries(self) -> None:
        self.assert_rejected("version 1.0.0 at line 2 has no entries", b"Version: 1.0.0\nDate: 25. 07. 2026\n")

    def test_rejects_entry_without_a_category(self) -> None:
        self.assert_rejected("entry at line 3 has no category", b"Version: 1.0.0\n    - A change.\n")

    def test_rejects_continuation_without_an_entry(self) -> None:
        self.assert_rejected(
            "continuation at line 4 has no entry",
            b"Version: 1.0.0\n  Changes:\n      Orphaned continuation.\n    - A change.\n",
        )

    def test_rejects_wrong_indentation(self) -> None:
        self.assert_rejected(
            "invalid changelog formatting at line 4",
            b"Version: 1.0.0\n  Changes:\n   - Three spaces.\n",
        )

    def test_rejects_tabs_and_trailing_whitespace(self) -> None:
        self.assert_rejected("contains a tab", b"Version: 1.0.0\n  Changes:\n    -\tA change.\n")
        self.assert_rejected(
            "has trailing whitespace", b"Version: 1.0.0\n  Changes:\n    - A change. \n"
        )

    def test_rejects_date_after_a_category(self) -> None:
        self.assert_rejected(
            "must come before any category",
            b"Version: 1.0.0\n  Changes:\n    - A change.\nDate: 25. 07. 2026\n",
        )

    def test_rejects_versions_out_of_order(self) -> None:
        self.assert_rejected(
            "must be older than 1.0.0",
            b"Version: 1.0.0\n  Changes:\n    - A change.\n",
            b"Version: 1.1.0\n  Changes:\n    - A change.\n",
        )

    def test_rejects_duplicate_versions(self) -> None:
        self.assert_rejected(
            "version is repeated",
            b"Version: 1.0.0\n  Changes:\n    - A change.\n",
            b"Version: 1.0.0\n  Changes:\n    - A change.\n",
        )

    def test_rejects_malformed_version_numbers(self) -> None:
        self.assert_rejected("malformed version", b"Version: 1.0\n  Changes:\n    - A change.\n")
        self.assert_rejected("malformed version", b"Version: 01.0.0\n  Changes:\n    - A change.\n")
        self.assert_rejected(
            "must be 0..65535 and not all zero", b"Version: 0.0.0\n  Changes:\n    - A change.\n"
        )
        self.assert_rejected(
            "must be 0..65535 and not all zero", b"Version: 1.0.65536\n  Changes:\n    - A change.\n"
        )

    def test_rejects_dangling_separator(self) -> None:
        data = changelog(b"Version: 1.0.0\n  Changes:\n    - A change.\n") + SEPARATOR + b"\n"

        with self.assertRaisesRegex(package_script.PackageError, "must be followed by a version"):
            package_script.parse_changelog(data)

    def test_rejects_changelog_without_version_heading(self) -> None:
        with self.assertRaisesRegex(package_script.PackageError, "line 1 must be exactly 99 dashes"):
            package_script.parse_changelog(b"Initial release\n")

    def test_rejects_empty_changelog(self) -> None:
        with self.assertRaisesRegex(package_script.PackageError, "is empty"):
            package_script.parse_changelog(b"")

    def test_rejects_non_utf8_changelog(self) -> None:
        with self.assertRaisesRegex(package_script.PackageError, "not UTF-8"):
            package_script.parse_changelog(b"\xffVersion: 1.0.0\n")


class PackageInvariantTest(unittest.TestCase):
    def test_repository_payload_is_valid(self) -> None:
        root = PACKAGE_SCRIPT.parents[1]
        payload = package_script.read_sources(root)
        manifest = package_script.load_manifest(payload["info.json"])

        name, version = package_script.validate_payload(payload)

        self.assertEqual(name, manifest["name"])
        self.assertEqual(version, manifest["version"])

    def test_manifest_version_must_match_newest_changelog_heading(self) -> None:
        root = PACKAGE_SCRIPT.parents[1]
        payload = package_script.read_sources(root)
        payload["changelog.txt"] = changelog(b"Version: 9.9.9\n  Changes:\n    - A change.\n")

        with self.assertRaisesRegex(
            package_script.PackageError,
            "newest changelog version does not match info.json",
        ):
            package_script.validate_payload(payload)


if __name__ == "__main__":
    unittest.main()
