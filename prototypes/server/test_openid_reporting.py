#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-or-later
"""A failure at one bridge must not hide the others. Needs no server."""
import unittest
from unittest import mock

import test_openid

PER_BRIDGE = [
    "test_token_is_accepted_and_login_flows_are_listed",
    "test_wrong_token_is_refused",
    "test_token_of_another_user_is_refused",
    "test_expired_token_is_refused",
    "test_known_gap_a_seen_token_outlives_its_expiry",
    "test_pinned_version_has_no_v4",
]


class ReportingTest(unittest.TestCase):
    def test_every_failing_bridge_is_reported(self):
        broken = mock.Mock(return_value=(500, {"errcode": "M_UNKNOWN"}))
        with mock.patch.multiple(test_openid, provision=broken, expire=mock.DEFAULT,
                                 openid_token=mock.DEFAULT):
            for name in PER_BRIDGE:
                with self.subTest(test=name):
                    case = test_openid.OpenIdTest(name)
                    case.alice = case.mallory = "@invented:matrix.test"
                    case.access_token = case.mallory_access_token = "invented"
                    result = unittest.TestResult()
                    case.run(result)
                    reported = [test.params["bridge"]
                                for test, _ in result.failures + result.errors
                                if hasattr(test, "params")]
                    self.assertEqual(sorted(reported), sorted(test_openid.BRIDGES))


if __name__ == "__main__":
    unittest.main()
