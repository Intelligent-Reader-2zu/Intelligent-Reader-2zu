import uuid

from django.contrib.auth import get_user_model
from django.core.cache import cache
from rest_framework.test import APITestCase

from .models import (
    Folder,
    Note,
    NoteFolderMembership,
    ReadingProgress,
    SyncChange,
    Tombstone,
)

User = get_user_model()


class SyncApiTests(APITestCase):
    push_url = "/api/v1/sync/push/"
    pull_url = "/api/v1/sync/pull/"
    password = "A-long-unique-password-84!"

    def setUp(self):
        cache.clear()
        self.user = User.objects.create_user(
            username="alice",
            email="alice@example.com",
            password=self.password,
        )
        self.other_user = User.objects.create_user(
            username="bob",
            email="bob@example.com",
            password=self.password,
        )
        response = self.client.post(
            "/api/v1/auth/token/",
            {"username": "alice", "password": self.password},
            format="json",
        )
        self.assertEqual(response.status_code, 200)
        self.client.credentials(HTTP_AUTHORIZATION=f"Bearer {response.data['access']}")
        self.document_id = uuid.uuid4()
        self.version_id = uuid.uuid4()

    def progress_operation(self, **overrides):
        operation = {
            "operation_id": str(uuid.uuid4()),
            "type": "progress.upsert",
            "document_id": str(self.document_id),
            "version_id": str(self.version_id),
            "position_kind": "page",
            "position_value": 12,
            "client_updated_at": "2026-11-26T10:00:00Z",
        }
        operation.update(overrides)
        return operation

    def note_operation(self, **overrides):
        operation = {
            "operation_id": str(uuid.uuid4()),
            "type": "note.upsert",
            "note_id": str(uuid.uuid4()),
            "title": "Reading notes",
            "document_id": str(self.document_id),
            "version_id": str(self.version_id),
            "content_format": "markdown",
            "content_markdown": "# Reading note\n\nA **Markdown** note.",
            "base_revision": 0,
            "client_updated_at": "2026-11-26T10:00:00Z",
            "anchor": {
                "kind": "page",
                "start": 0,
                "end": 12,
                "page": 3,
            },
        }
        operation.update(overrides)
        return operation

    def folder_operation(self, **overrides):
        operation = {
            "operation_id": str(uuid.uuid4()),
            "type": "folder.upsert",
            "folder_id": str(uuid.uuid4()),
            "name": "Research",
            "parent_folder_id": None,
        }
        operation.update(overrides)
        return operation

    def membership_operation(self, note_id, folder_id, **overrides):
        operation = {
            "operation_id": str(uuid.uuid4()),
            "type": "membership.set",
            "note_id": str(note_id),
            "folder_id": str(folder_id) if folder_id else None,
        }
        operation.update(overrides)
        return operation

    def push(self, operation):
        return self.client.post(
            self.push_url,
            {"operations": [operation]},
            format="json",
        )

    def test_sync_endpoints_require_authentication(self):
        self.client.credentials()

        push = self.client.post(
            self.push_url,
            {"operations": [self.progress_operation()]},
            format="json",
        )
        pull = self.client.get(self.pull_url)

        self.assertEqual(push.status_code, 401)
        self.assertEqual(pull.status_code, 401)

    def test_progress_push_is_idempotent_and_pull_uses_user_cursor(self):
        operation = self.progress_operation()

        first = self.push(operation)
        replay = self.push(operation)
        pull = self.client.get(self.pull_url)

        self.assertEqual(first.status_code, 200, first.data)
        self.assertEqual(first.data["results"][0]["status"], "applied")
        self.assertFalse(first.data["results"][0]["replayed"])
        self.assertTrue(replay.data["results"][0]["replayed"])
        self.assertEqual(SyncChange.objects.filter(user=self.user).count(), 1)
        self.assertEqual(len(pull.data["changes"]), 1)
        self.assertEqual(pull.data["next_cursor"], 1)
        self.assertEqual(pull.data["changes"][0]["data"]["position_value"], 12)

        self.client.force_authenticate(user=self.other_user)
        other_pull = self.client.get(self.pull_url)
        self.assertEqual(other_pull.data["changes"], [])
        self.assertEqual(other_pull.data["next_cursor"], 0)

    def test_older_progress_update_does_not_replace_newer_position(self):
        self.push(self.progress_operation())
        stale = self.progress_operation(
            operation_id=str(uuid.uuid4()),
            position_value=4,
            client_updated_at="2026-11-26T09:00:00Z",
        )

        response = self.push(stale)

        self.assertEqual(response.data["results"][0]["status"], "stale")
        progress = ReadingProgress.objects.get(user=self.user)
        self.assertEqual(progress.position_value, 12)
        self.assertEqual(SyncChange.objects.filter(user=self.user).count(), 1)

    def test_markdown_note_revision_conflict_is_reported_without_overwrite(self):
        original = self.note_operation()
        note_id = original["note_id"]
        created = self.push(original)
        updated = self.note_operation(
            operation_id=str(uuid.uuid4()),
            note_id=note_id,
            base_revision=1,
            content_markdown="# Updated note",
            client_updated_at="2026-11-26T11:00:00Z",
        )
        update_response = self.push(updated)
        conflict = self.note_operation(
            operation_id=str(uuid.uuid4()),
            note_id=note_id,
            base_revision=1,
            content_markdown="# Offline conflicting edit",
            client_updated_at="2026-11-26T11:30:00Z",
        )
        conflict_response = self.push(conflict)
        pull = self.client.get(self.pull_url)

        self.assertEqual(created.data["results"][0]["revision"], 1)
        self.assertEqual(update_response.data["results"][0]["revision"], 2)
        self.assertEqual(conflict_response.data["results"][0]["status"], "conflict")
        self.assertEqual(conflict_response.data["results"][0]["revision"], 2)
        note = Note.objects.get(user=self.user, note_id=note_id)
        self.assertEqual(note.content_markdown, "# Updated note")
        self.assertEqual(note.content_format, "markdown")
        note_change = next(item for item in pull.data["changes"] if item["entity_type"] == "note")
        self.assertEqual(note_change["data"]["revision"], 2)
        self.assertEqual(note_change["data"]["title"], "Reading notes")
        self.assertEqual(note_change["data"]["content_markdown"], "# Updated note")

    def test_standalone_note_sync_preserves_title_and_markdown_separately(self):
        operation = self.note_operation(document_id=None, version_id=None)

        response = self.push(operation)
        pull = self.client.get(self.pull_url)

        self.assertEqual(response.status_code, 200, response.data)
        note = Note.objects.get(user=self.user, note_id=operation["note_id"])
        self.assertEqual(note.title, "Reading notes")
        self.assertIsNone(note.document_id)
        self.assertIsNone(note.version_id)
        payload = pull.data["changes"][0]["data"]
        self.assertEqual(payload["title"], "Reading notes")
        self.assertIsNone(payload["document_id"])
        self.assertIsNone(payload["version_id"])
        self.assertEqual(payload["content_markdown"], "# Reading note\n\nA **Markdown** note.")

    def test_legacy_note_push_without_title_remains_compatible(self):
        operation = self.note_operation()
        operation.pop("title")

        response = self.push(operation)

        self.assertEqual(response.status_code, 200, response.data)
        note = Note.objects.get(user=self.user, note_id=operation["note_id"])
        self.assertEqual(note.title, "")

    def test_standalone_note_can_have_empty_markdown_body(self):
        operation = self.note_operation(
            document_id=None,
            version_id=None,
            content_markdown="",
        )

        response = self.push(operation)

        self.assertEqual(response.status_code, 200, response.data)
        note = Note.objects.get(user=self.user, note_id=operation["note_id"])
        self.assertEqual(note.title, "Reading notes")
        self.assertEqual(note.content_markdown, "")

    def test_note_delete_creates_tombstone_and_removes_markdown_body(self):
        operation = self.note_operation()
        self.push(operation)
        delete = {
            "operation_id": str(uuid.uuid4()),
            "type": "note.delete",
            "entity_id": operation["note_id"],
        }

        response = self.push(delete)
        pull = self.client.get(self.pull_url)

        self.assertEqual(response.data["results"][0]["status"], "deleted")
        self.assertFalse(Note.objects.filter(user=self.user, note_id=operation["note_id"]).exists())
        self.assertTrue(
            Tombstone.objects.filter(
                user=self.user,
                entity_type=Tombstone.EntityType.NOTE,
                entity_id=operation["note_id"],
            ).exists()
        )
        change = next(item for item in pull.data["changes"] if item["entity_type"] == "note")
        self.assertEqual(change["action"], "delete")
        self.assertEqual(change["data"]["entity_id"], operation["note_id"])

    def test_document_tombstone_does_not_cascade_delete_notes(self):
        note = self.note_operation()
        self.push(note)
        delete = {
            "operation_id": str(uuid.uuid4()),
            "type": "document.delete",
            "entity_id": str(self.document_id),
        }

        response = self.push(delete)

        self.assertEqual(response.data["results"][0]["status"], "deleted")
        self.assertTrue(Note.objects.filter(user=self.user, note_id=note["note_id"]).exists())

    def test_unknown_source_file_fields_are_rejected(self):
        operation = self.note_operation(file_path="C:/private/book.pdf")

        response = self.push(operation)

        self.assertEqual(response.status_code, 400)
        self.assertFalse(Note.objects.filter(user=self.user).exists())

    def test_note_anchor_accepts_only_numeric_locator_metadata(self):
        operation = self.note_operation(
            anchor={
                "kind": "offset",
                "start": 10,
                "end": 20,
                "text": "source excerpt",
            }
        )

        response = self.push(operation)

        self.assertEqual(response.status_code, 400)
        self.assertFalse(Note.objects.filter(user=self.user).exists())

    def test_folder_tree_and_membership_sync_as_separate_entities(self):
        parent = self.folder_operation(name="Research")
        child = self.folder_operation(
            name="Drafts",
            parent_folder_id=parent["folder_id"],
        )
        self.assertEqual(self.push(parent).data["results"][0]["status"], "applied")
        self.assertEqual(self.push(child).data["results"][0]["status"], "applied")

        note = self.note_operation()
        self.assertEqual(self.push(note).data["results"][0]["status"], "applied")
        membership = self.membership_operation(
            note["note_id"],
            child["folder_id"],
        )
        response = self.push(membership)
        replay = self.push(membership)
        pull = self.client.get(self.pull_url)

        self.assertEqual(response.data["results"][0]["status"], "applied")
        self.assertFalse(response.data["results"][0]["replayed"])
        self.assertTrue(replay.data["results"][0]["replayed"])
        self.assertEqual(
            NoteFolderMembership.objects.get(
                user=self.user,
                note_id=note["note_id"],
            ).folder.folder_id,
            uuid.UUID(child["folder_id"]),
        )
        changes = pull.data["changes"]
        self.assertEqual(
            [change["entity_type"] for change in changes],
            ["folder", "folder", "note", "membership"],
        )
        self.assertEqual(changes[1]["data"]["parent_folder_id"], parent["folder_id"])
        self.assertEqual(changes[3]["data"]["folder_id"], child["folder_id"])
        self.assertEqual(SyncChange.objects.filter(user=self.user).count(), 4)

        self.client.force_authenticate(user=self.other_user)
        self.assertEqual(self.client.get(self.pull_url).data["changes"], [])
        self.assertFalse(
            Folder.objects.filter(
                user=self.other_user,
                folder_id=parent["folder_id"],
            ).exists()
        )

    def test_offline_same_name_folder_creates_receive_unique_names(self):
        first = self.folder_operation(name="Reading")
        second = self.folder_operation(name="reading")

        first_result = self.push(first).data["results"][0]
        second_result = self.push(second).data["results"][0]

        self.assertEqual(first_result["name"], "Reading")
        self.assertEqual(second_result["name"], "reading (2)")
        self.assertEqual(
            set(
                Folder.objects.filter(user=self.user).values_list("name", flat=True)
            ),
            {"Reading", "reading (2)"},
        )

    def test_folder_name_with_only_whitespace_is_rejected(self):
        response = self.push(self.folder_operation(name="   "))

        self.assertEqual(response.status_code, 400)
        self.assertFalse(Folder.objects.filter(user=self.user).exists())

    def test_folder_parent_is_account_scoped_and_must_arrive_first(self):
        foreign_parent = self.folder_operation()
        self.client.force_authenticate(user=self.other_user)
        self.assertEqual(self.push(foreign_parent).status_code, 200)
        self.client.force_authenticate(user=self.user)

        invalid_child = self.folder_operation(
            parent_folder_id=foreign_parent["folder_id"],
        )
        response = self.push(invalid_child)

        self.assertEqual(response.data["results"][0]["status"], "invalid_parent")
        self.assertFalse(Folder.objects.filter(user=self.user).exists())

    def test_folder_parent_updates_cannot_create_a_cycle(self):
        root = self.folder_operation(name="Root")
        child = self.folder_operation(
            name="Child",
            parent_folder_id=root["folder_id"],
        )
        self.push(root)
        self.push(child)
        cyclic_update = self.folder_operation(
            folder_id=root["folder_id"],
            name="Root",
            parent_folder_id=child["folder_id"],
        )

        response = self.push(cyclic_update)

        self.assertEqual(response.data["results"][0]["status"], "invalid_parent")
        root_folder = Folder.objects.get(user=self.user, folder_id=root["folder_id"])
        self.assertIsNone(root_folder.parent_id)
        self.assertEqual(
            Folder.objects.get(user=self.user, folder_id=child["folder_id"]).parent_id,
            root_folder.id,
        )

    def test_folder_delete_requires_empty_folder_and_tombstone_prevents_resurrection(self):
        folder = self.folder_operation()
        self.push(folder)
        note = self.note_operation()
        self.push(note)
        self.push(self.membership_operation(note["note_id"], folder["folder_id"]))
        delete = {
            "operation_id": str(uuid.uuid4()),
            "type": "folder.delete",
            "entity_id": folder["folder_id"],
        }

        blocked = self.push(delete).data["results"][0]
        self.assertEqual(blocked["status"], "not_empty")
        self.assertTrue(Folder.objects.filter(user=self.user).exists())

        self.push(self.membership_operation(note["note_id"], None))
        retry_delete = {
            **delete,
            "operation_id": str(uuid.uuid4()),
        }
        deleted = self.push(retry_delete).data["results"][0]
        replay = self.push(retry_delete).data["results"][0]
        resurrection = self.push(
            self.folder_operation(
                folder_id=folder["folder_id"],
                name="Restored",
            )
        ).data["results"][0]
        pull = self.client.get(self.pull_url)

        self.assertEqual(deleted["status"], "deleted")
        self.assertFalse(deleted["replayed"])
        self.assertEqual(replay["status"], "deleted")
        self.assertTrue(replay["replayed"])
        self.assertEqual(resurrection["status"], "deleted")
        self.assertFalse(Folder.objects.filter(user=self.user).exists())
        self.assertTrue(
            Tombstone.objects.filter(
                user=self.user,
                entity_type=Tombstone.EntityType.FOLDER,
                entity_id=folder["folder_id"],
            ).exists()
        )
        folder_changes = [
            change for change in pull.data["changes"] if change["entity_type"] == "folder"
        ]
        self.assertEqual(folder_changes[-1]["action"], "delete")
        self.assertEqual(folder_changes[-1]["data"]["entity_type"], "folder")

    def test_note_delete_clears_membership_and_publishes_membership_delete(self):
        folder = self.folder_operation()
        self.push(folder)
        note = self.note_operation()
        self.push(note)
        self.push(self.membership_operation(note["note_id"], folder["folder_id"]))
        delete = {
            "operation_id": str(uuid.uuid4()),
            "type": "note.delete",
            "entity_id": note["note_id"],
        }

        self.push(delete)
        pull = self.client.get(self.pull_url)

        self.assertFalse(
            NoteFolderMembership.objects.filter(
                user=self.user,
                note_id=note["note_id"],
            ).exists()
        )
        membership_delete = next(
            change
            for change in pull.data["changes"]
            if change["entity_type"] == "membership"
            and change["action"] == "delete"
        )
        self.assertEqual(membership_delete["data"]["entity_id"], note["note_id"])
