import unittest

from device_smoke import PKG, launcher_component, session_is_playing


class DeviceEvidenceTest(unittest.TestCase):
    def test_only_the_installed_package_launcher_is_accepted(self):
        self.assertEqual(f"{PKG}/.MainActivity",
                         launcher_component(f"priority=0 preferredOrder=0 match=0x108000\n{PKG}/.MainActivity"))
        for invalid in ("No activity found", "other.app/.MainActivity", f"{PKG}.impostor/.MainActivity"):
            with self.assertRaises(AssertionError):
                launcher_component(invalid)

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
