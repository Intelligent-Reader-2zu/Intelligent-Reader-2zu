from django.contrib.auth import get_user_model
from rest_framework.test import APITestCase

User = get_user_model()


class AccountApiTests(APITestCase):
    register_url = "/api/v1/auth/register/"
    token_url = "/api/v1/auth/token/"
    refresh_url = "/api/v1/auth/token/refresh/"
    logout_url = "/api/v1/auth/logout/"
    me_url = "/api/v1/auth/me/"

    def register(self, username, email):
        return self.client.post(
            self.register_url,
            {
                "username": username,
                "email": email,
                "password": "A-long-unique-password-84!",
            },
            format="json",
        )

    def token_pair(self, username):
        response = self.client.post(
            self.token_url,
            {
                "username": username,
                "password": "A-long-unique-password-84!",
            },
            format="json",
        )
        self.assertEqual(response.status_code, 200, response.data)
        return response.data

    def test_health_check_reports_database(self):
        response = self.client.get("/api/v1/health/")

        self.assertEqual(response.status_code, 200)
        self.assertEqual(response.data, {"status": "ok", "database": "ok"})

    def test_register_hashes_password_and_normalizes_email(self):
        response = self.register("alice", "Alice@Example.com")

        self.assertEqual(response.status_code, 201, response.data)
        self.assertEqual(response.data["email"], "alice@example.com")
        user = User.objects.get(username="alice")
        self.assertNotEqual(user.password, "A-long-unique-password-84!")
        self.assertTrue(user.check_password("A-long-unique-password-84!"))
        self.assertFalse(user.is_staff)
        self.assertFalse(user.is_superuser)

    def test_register_rejects_admin_privilege_fields(self):
        response = self.client.post(
            self.register_url,
            {
                "username": "alice",
                "email": "alice@example.com",
                "password": "A-long-unique-password-84!",
                "is_staff": True,
                "is_superuser": True,
            },
            format="json",
        )

        self.assertEqual(response.status_code, 201, response.data)
        user = User.objects.get(username="alice")
        self.assertFalse(user.is_staff)
        self.assertFalse(user.is_superuser)

    def test_duplicate_email_is_rejected_case_insensitively(self):
        self.assertEqual(self.register("alice", "Alice@Example.com").status_code, 201)

        response = self.register("alice2", "ALICE@example.com")

        self.assertEqual(response.status_code, 400)
        self.assertFalse(User.objects.filter(username="alice2").exists())

    def test_weak_password_is_rejected(self):
        response = self.client.post(
            self.register_url,
            {
                "username": "alice",
                "email": "alice@example.com",
                "password": "1234567890",
            },
            format="json",
        )

        self.assertEqual(response.status_code, 400)
        self.assertIn("password", response.data)

    def test_private_account_endpoint_requires_authentication(self):
        response = self.client.get(self.me_url)

        self.assertEqual(response.status_code, 401)

    def test_each_token_only_resolves_to_its_own_account(self):
        first_user = User.objects.create_user(
            username="alice",
            email="alice@example.com",
            password="A-long-unique-password-84!",
        )
        second_user = User.objects.create_user(
            username="bob",
            email="bob@example.com",
            password="A-long-unique-password-84!",
        )
        first_tokens = self.token_pair("alice")
        second_tokens = self.token_pair("bob")

        self.client.credentials(HTTP_AUTHORIZATION=f"Bearer {first_tokens['access']}")
        first_response = self.client.get(self.me_url, {"user_id": second_user.pk})
        self.client.credentials(HTTP_AUTHORIZATION=f"Bearer {second_tokens['access']}")
        second_response = self.client.get(self.me_url, {"user_id": first_user.pk})

        self.assertEqual(first_response.status_code, 200)
        self.assertEqual(first_response.data["id"], first_user.pk)
        self.assertEqual(second_response.status_code, 200)
        self.assertEqual(second_response.data["id"], second_user.pk)

    def test_logout_blacklists_refresh_token(self):
        self.register("alice", "alice@example.com")
        tokens = self.token_pair("alice")
        self.client.credentials(HTTP_AUTHORIZATION=f"Bearer {tokens['access']}")

        logout_response = self.client.post(
            self.logout_url,
            {"refresh": tokens["refresh"]},
            format="json",
        )
        refresh_response = self.client.post(
            self.refresh_url,
            {"refresh": tokens["refresh"]},
            format="json",
        )

        self.assertEqual(logout_response.status_code, 205)
        self.assertEqual(refresh_response.status_code, 401)

    def test_user_cannot_revoke_another_users_refresh_token(self):
        self.register("alice", "alice@example.com")
        self.register("bob", "bob@example.com")
        alice_tokens = self.token_pair("alice")
        bob_tokens = self.token_pair("bob")
        self.client.credentials(HTTP_AUTHORIZATION=f"Bearer {alice_tokens['access']}")

        response = self.client.post(
            self.logout_url,
            {"refresh": bob_tokens["refresh"]},
            format="json",
        )
        refresh_response = self.client.post(
            self.refresh_url,
            {"refresh": bob_tokens["refresh"]},
            format="json",
        )

        self.assertEqual(response.status_code, 400)
        self.assertEqual(refresh_response.status_code, 200)
