#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-or-later
"""Prototype 5: the four bridges accept Matrix OpenID tokens at whoami."""
import unittest
from urllib.parse import quote

from matrix import HOMESERVER, call, create_user, request, sql

BRIDGES = {"whatsapp": 18318, "signal": 18328, "telegram": 18317, "meta": 18319,
           "instagram": 18320}


def openid_token(user, access_token):
    path = f"/_matrix/client/v3/user/{quote(user)}/openid/request_token"
    return call("POST", path, {}, access_token)["access_token"]


def provision(bridge, path, user, token):
    url = f"http://127.0.0.1:{BRIDGES[bridge]}/_matrix/provision/{path}?user_id={quote(user)}"
    return request("GET", url, token=token)


def expire(token):
    """Moves the end of the token's life into the past, in Synapse's database."""
    assert token.isalnum()
    sql(f"UPDATE open_id_tokens SET ts_valid_until_ms = 1 WHERE token = '{token}'")


class OpenIdTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.alice, cls.access_token, _ = create_user("alice")
        cls.mallory, cls.mallory_access_token, _ = create_user("mallory")

    def new_token(self):
        return openid_token(self.alice, self.access_token)

    def assert_refused(self, answer):
        self.assertEqual((answer[0], answer[1]["errcode"]), (401, "M_UNKNOWN_TOKEN"))

    def test_token_is_accepted_and_login_flows_are_listed(self):
        token = self.new_token()
        for bridge in BRIDGES:
            with self.subTest(bridge=bridge):
                status, whoami = provision(bridge, "v3/whoami", self.alice, f"openid:{token}")
                self.assertEqual(status, 200, whoami)
                self.assertTrue(whoami["login_flows"])
                status, flows = provision(bridge, "v3/login/flows", self.alice, f"openid:{token}")
                self.assertEqual((status, flows["flows"]), (200, whoami["login_flows"]))
                print(bridge, whoami["network"]["network_id"], whoami["bridge_bot"],
                      [flow["id"] for flow in whoami["login_flows"]])

    def test_wrong_token_is_refused(self):
        for bridge in BRIDGES:
            with self.subTest(bridge=bridge):
                self.assert_refused(provision(bridge, "v3/whoami", self.alice, "openid:wrong"))

    def test_token_of_another_user_is_refused(self):
        token = openid_token(self.mallory, self.mallory_access_token)
        for bridge in BRIDGES:
            with self.subTest(bridge=bridge):
                self.assert_refused(provision(bridge, "v3/whoami", self.alice, f"openid:{token}"))

    def test_expired_token_is_refused(self):
        token = self.new_token()
        expire(token)
        for bridge in BRIDGES:
            with self.subTest(bridge=bridge):
                self.assert_refused(provision(bridge, "v3/whoami", self.alice, f"openid:{token}"))

    def test_known_gap_a_seen_token_outlives_its_expiry(self):
        """Bridges remember a checked token for an hour (matrixAuthCache in mautrix-go)."""
        token = self.new_token()
        for bridge in BRIDGES:
            with self.subTest(bridge=bridge):
                provision(bridge, "v3/whoami", self.alice, f"openid:{token}")
        expire(token)
        for bridge in BRIDGES:
            with self.subTest(bridge=bridge):
                status, _ = provision(bridge, "v3/whoami", self.alice, f"openid:{token}")
                self.assertEqual(status, 200)

    def test_token_gives_no_access_to_the_account(self):
        status, _ = request("GET", HOMESERVER + "/_matrix/client/v3/account/whoami",
                            token=self.new_token())
        self.assertEqual(status, 401)

    def test_pinned_version_has_no_v4(self):
        token = self.new_token()
        for bridge in BRIDGES:
            with self.subTest(bridge=bridge):
                status, answer = provision(bridge, "v4/whoami", self.alice, f"openid:{token}")
                self.assertEqual((status, answer["errcode"]), (404, "M_UNRECOGNIZED"))


if __name__ == "__main__":
    unittest.main()
