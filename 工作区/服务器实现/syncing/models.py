import uuid

from django.conf import settings
from django.db import models


class ReadingProgress(models.Model):
    class PositionKind(models.TextChoices):
        PAGE = "page", "Page"
        OFFSET = "offset", "Text offset"
        BLOCK = "block", "Block"

    id = models.UUIDField(primary_key=True, default=uuid.uuid4, editable=False)
    user = models.ForeignKey(
        settings.AUTH_USER_MODEL,
        on_delete=models.CASCADE,
        related_name="reading_progress",
    )
    document_id = models.UUIDField()
    version_id = models.UUIDField()
    position_kind = models.CharField(max_length=16, choices=PositionKind.choices)
    position_value = models.PositiveBigIntegerField()
    client_updated_at = models.DateTimeField()
    updated_at = models.DateTimeField(auto_now=True)

    class Meta:
        constraints = [
            models.UniqueConstraint(
                fields=("user", "document_id", "version_id"),
                name="sync_progress_user_document_version_uniq",
            )
        ]
        indexes = [
            models.Index(fields=("user", "updated_at"), name="sync_progress_user_updated_idx")
        ]


class Note(models.Model):
    class ContentFormat(models.TextChoices):
        MARKDOWN = "markdown", "Markdown"

    class AnchorKind(models.TextChoices):
        PAGE = "page", "Page range"
        OFFSET = "offset", "Text offset range"
        BLOCK = "block", "Block range"

    note_id = models.UUIDField(default=uuid.uuid4, editable=False)
    user = models.ForeignKey(
        settings.AUTH_USER_MODEL,
        on_delete=models.CASCADE,
        related_name="synced_notes",
    )
    title = models.CharField(max_length=120, blank=True, default="")
    document_id = models.UUIDField(null=True, blank=True)
    version_id = models.UUIDField(null=True, blank=True)
    content_format = models.CharField(
        max_length=16,
        choices=ContentFormat.choices,
        default=ContentFormat.MARKDOWN,
    )
    content_markdown = models.TextField()
    anchor_kind = models.CharField(max_length=16, choices=AnchorKind.choices, blank=True)
    anchor_start = models.PositiveBigIntegerField(null=True, blank=True)
    anchor_end = models.PositiveBigIntegerField(null=True, blank=True)
    anchor_page = models.PositiveIntegerField(null=True, blank=True)
    revision = models.PositiveIntegerField(default=1)
    client_updated_at = models.DateTimeField()
    created_at = models.DateTimeField(auto_now_add=True)
    updated_at = models.DateTimeField(auto_now=True)

    class Meta:
        constraints = [
            models.UniqueConstraint(
                fields=("user", "note_id"),
                name="sync_note_user_note_id_uniq",
            )
        ]
        indexes = [
            models.Index(fields=("user", "updated_at"), name="sync_note_user_updated_idx")
        ]


class Folder(models.Model):
    folder_id = models.UUIDField(default=uuid.uuid4, editable=False)
    user = models.ForeignKey(
        settings.AUTH_USER_MODEL,
        on_delete=models.CASCADE,
        related_name="synced_folders",
    )
    parent = models.ForeignKey(
        "self",
        db_column="parent_folder_id",
        null=True,
        blank=True,
        on_delete=models.PROTECT,
        related_name="children",
    )
    name = models.CharField(max_length=80)
    created_at = models.DateTimeField(auto_now_add=True)
    updated_at = models.DateTimeField(auto_now=True)

    class Meta:
        constraints = [
            models.UniqueConstraint(
                fields=("user", "folder_id"),
                name="sync_folder_user_folder_uniq",
            )
        ]
        indexes = [
            models.Index(fields=("user", "parent"), name="sync_folder_user_parent_idx")
        ]


class NoteFolderMembership(models.Model):
    user = models.ForeignKey(
        settings.AUTH_USER_MODEL,
        on_delete=models.CASCADE,
        related_name="note_folder_memberships",
    )
    note_id = models.UUIDField()
    folder = models.ForeignKey(
        Folder,
        db_column="folder_id",
        null=True,
        blank=True,
        on_delete=models.PROTECT,
        related_name="memberships",
    )
    updated_at = models.DateTimeField(auto_now=True)

    class Meta:
        constraints = [
            models.UniqueConstraint(
                fields=("user", "note_id"),
                name="sync_membership_user_note_uniq",
            )
        ]
        indexes = [
            models.Index(
                fields=("user", "folder"),
                name="sync_mem_user_folder_idx",
            )
        ]


class Tombstone(models.Model):
    class EntityType(models.TextChoices):
        DOCUMENT = "document", "Document"
        NOTE = "note", "Note"
        FOLDER = "folder", "Folder"

    user = models.ForeignKey(
        settings.AUTH_USER_MODEL,
        on_delete=models.CASCADE,
        related_name="sync_tombstones",
    )
    entity_type = models.CharField(max_length=16, choices=EntityType.choices)
    entity_id = models.UUIDField()
    deleted_at = models.DateTimeField(auto_now=True)

    class Meta:
        constraints = [
            models.UniqueConstraint(
                fields=("user", "entity_type", "entity_id"),
                name="sync_tombstone_user_entity_uniq",
            )
        ]
        indexes = [
            models.Index(fields=("user", "deleted_at"), name="sync_tomb_user_del_idx")
        ]


class SyncState(models.Model):
    user = models.OneToOneField(
        settings.AUTH_USER_MODEL,
        on_delete=models.CASCADE,
        related_name="sync_state",
    )
    sequence = models.PositiveBigIntegerField(default=0)


class SyncChange(models.Model):
    class EntityType(models.TextChoices):
        PROGRESS = "progress", "Reading progress"
        NOTE = "note", "Note"
        DOCUMENT = "document", "Document"
        FOLDER = "folder", "Folder"
        MEMBERSHIP = "membership", "Note folder membership"

    class Action(models.TextChoices):
        UPSERT = "upsert", "Upsert"
        DELETE = "delete", "Delete"

    user = models.ForeignKey(
        settings.AUTH_USER_MODEL,
        on_delete=models.CASCADE,
        related_name="sync_changes",
    )
    sequence = models.PositiveBigIntegerField()
    entity_type = models.CharField(max_length=16, choices=EntityType.choices)
    entity_id = models.UUIDField()
    action = models.CharField(max_length=8, choices=Action.choices)
    created_at = models.DateTimeField(auto_now_add=True)

    class Meta:
        constraints = [
            models.UniqueConstraint(
                fields=("user", "sequence"),
                name="sync_change_user_sequence_uniq",
            )
        ]
        indexes = [
            models.Index(fields=("user", "sequence"), name="sync_change_user_sequence_idx")
        ]


class SyncOperation(models.Model):
    user = models.ForeignKey(
        settings.AUTH_USER_MODEL,
        on_delete=models.CASCADE,
        related_name="sync_operations",
    )
    operation_id = models.UUIDField()
    result = models.JSONField(default=dict)
    created_at = models.DateTimeField(auto_now_add=True)

    class Meta:
        constraints = [
            models.UniqueConstraint(
                fields=("user", "operation_id"),
                name="sync_operation_user_id_uniq",
            )
        ]
