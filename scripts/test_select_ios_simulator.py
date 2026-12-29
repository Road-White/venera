import unittest

from select_ios_simulator import select_device


class DeviceSelectionTest(unittest.TestCase):
    def test_newest_available_iphone(self):
        def iphone(device_type, available=True):
            return {"name": "iPhone 17", "deviceTypeIdentifier": device_type, "isAvailable": available}
        data = {"devices": {
            "com.apple.CoreSimulator.SimRuntime.iOS-9-0": [iphone("old")],
            "com.apple.CoreSimulator.SimRuntime.iOS-26-0": [
                iphone("new"), iphone("unavailable", False),
                {"name": "iPad", "deviceTypeIdentifier": "tablet", "isAvailable": True},
            ],
            "com.apple.CoreSimulator.SimRuntime.tvOS-30-0": [iphone("wrong-platform")],
        }}
        self.assertEqual(select_device(data), ("com.apple.CoreSimulator.SimRuntime.iOS-26-0", "new"))

    def test_no_available_iphone_fails(self):
        with self.assertRaisesRegex(ValueError, "No available iPhone"):
            select_device({"devices": {}})


if __name__ == "__main__":
    unittest.main()
