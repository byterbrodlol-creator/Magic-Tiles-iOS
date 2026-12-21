import unittest
from unittest.mock import Mock, call

from device_smoke import PKG, Phone, launcher_component, session_is_playing


class DeviceEvidenceTest(unittest.TestCase):
    def test_only_the_installed_package_launcher_is_accepted(self):
        self.assertEqual(f"{PKG}/.MainActivity",
                         launcher_component(f"priority=0 preferredOrder=0 match=0x108000\n{PKG}/.MainActivity"))
        for invalid in ("No activity found", "other.app/.MainActivity", f"{PKG}.impostor/.MainActivity"):
            with self.assertRaises(AssertionError):
                launcher_component(invalid)

    def test_empty_visuals_use_navigable_real_controls_in_each_appearance(self):
        phone = Mock(spec=Phone)
        Phone.capture_empty_surfaces(phone)
        self.assertEqual(phone.mock_calls, [
            call.tap("Open player"), call.element("Import a song first"),
            call.capture("03c-player-empty-before-import"),
            call.tap("Open settings"), call.element("Open recap"),
            call.capture("03d-settings-empty-before-import"),
            *[action for key, theme in (("spectrum", "Spectrum"), ("ios18", "iOS 18"), ("ios26", "iOS 26"))
              for action in (call.tap(theme), call.tap("Open recap"), call.element("Close recap"),
                             call.capture(f"04-empty-recap-{key}"), call.tap("Close recap"), call.element("Open recap"))],
        ])
        phone.import_and_play.assert_not_called()
        self.assertEqual(phone.stage, "empty-recap-ios26-before-import")

    def test_title_and_state_must_belong_to_magic_tiles(self):
        title = "Port Test Recording"

        def report(package, state, track):
            return f"""    SessionName {package}
      ownerPid=3000, ownerUid=1234, userId=0
      package={package}
      state=PlaybackState {{state={state}, position=522, buffered position=1000}}
      metadata: {track}, Test Artist, null
      queueTitle=null, size=1
"""
        self.assertTrue(session_is_playing(report(PKG, 3, title), title))
        self.assertFalse(session_is_playing(report(PKG, 2, title) + report("other.app", 3, title), title))
        self.assertFalse(session_is_playing(report(PKG, 3, "Unrelated") + report("other.app", 3, title), title))
        self.assertFalse(session_is_playing(report(PKG+".impostor", 3, title), title))


if __name__ == "__main__":
    unittest.main()
