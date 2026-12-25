from django.db import transaction
from rest_framework import status
from rest_framework.permissions import IsAuthenticated
from rest_framework.response import Response
from rest_framework.views import APIView

from .models import (
    Folder,
    Note,
    NoteFolderMembership,
    ReadingProgress,
    SyncChange,
    SyncOperation,
    SyncState,
    Tombstone,
)
from .serializers import SyncPushSerializer


def _isoformat(value):
    return value.isoformat().replace("+00:00", "Z")


def _append_change(user, entity_type, entity_id, action):
    state, _ = SyncState.objects.get_or_create(user=user)
    state = SyncState.objects.select_for_update().get(pk=state.pk)
    state.sequence += 1
    state.save(update_fields=("sequence",))
    SyncChange.objects.create(
        user=user,
        sequence=state.sequence,
        entity_type=entity_type,
        entity_id=entity_id,
        action=action,
    )


def _apply_progress(user, operation):
    if Tombstone.objects.filter(
        user=user,
        entity_type=Tombstone.EntityType.DOCUMENT,
        entity_id=operation["document_id"],
    ).exists():
        return {"status": "deleted", "revision": None}

    progress = (
        ReadingProgress.objects.select_for_update()
        .filter(
            user=user,
            document_id=operation["document_id"],
            version_id=operation["version_id"],
        )
        .first()
    )
    if progress and operation["client_updated_at"] <= progress.client_updated_at:
        return {"status": "stale", "revision": None}

    if progress is None:
        progress = ReadingProgress(
            user=user,
            document_id=operation["document_id"],
            version_id=operation["version_id"],
        )
    progress.position_kind = operation["position_kind"]
    progress.position_value = operation["position_value"]
    progress.client_updated_at = operation["client_updated_at"]
    progress.save()
    _append_change(user, SyncChange.EntityType.PROGRESS, progress.id, SyncChange.Action.UPSERT)
    return {"status": "applied", "revision": None}


def _apply_note(user, operation):
    note_id = operation["note_id"]
    if Tombstone.objects.filter(
        user=user,
        entity_type=Tombstone.EntityType.NOTE,
        entity_id=note_id,
    ).exists():
        return {"status": "deleted", "revision": None}

    note = Note.objects.select_for_update().filter(user=user, note_id=note_id).first()
    document_id = operation.get("document_id")
    if note is None and document_id and Tombstone.objects.filter(
        user=user,
        entity_type=Tombstone.EntityType.DOCUMENT,
        entity_id=document_id,
    ).exists():
        return {"status": "document_deleted", "revision": None}

    base_revision = operation["base_revision"]
    if note is None and base_revision != 0:
        return {"status": "conflict", "revision": 0}
    if note is not None and base_revision != note.revision:
        return {"status": "conflict", "revision": note.revision}

    anchor = operation["anchor"]
    if note is None:
        note = Note(user=user, note_id=note_id, revision=1)
    else:
        note.revision += 1

    if "title" in operation:
        note.title = operation["title"]
    note.document_id = document_id
    note.version_id = operation.get("version_id")
    note.content_format = operation["content_format"]
    note.content_markdown = operation["content_markdown"]
    note.client_updated_at = operation["client_updated_at"]
    note.anchor_kind = anchor["kind"] if anchor else ""
    note.anchor_start = anchor["start"] if anchor else None
    note.anchor_end = anchor["end"] if anchor else None
    note.anchor_page = anchor.get("page") if anchor else None
    note.save()
    _append_change(user, SyncChange.EntityType.NOTE, note.note_id, SyncChange.Action.UPSERT)
    return {"status": "applied", "revision": note.revision}


def _folder_payload(folder):
    return {
        "folder_id": str(folder.folder_id),
        "parent_folder_id": str(folder.parent.folder_id) if folder.parent_id else None,
        "name": folder.name,
        "updated_at": _isoformat(folder.updated_at),
    }


def _unique_folder_name(user, folder_id, parent_id, requested_name):
    base_name = requested_name.strip()
    sibling_names = {
        name.casefold()
        for name in Folder.objects.filter(user=user, parent_id=parent_id)
        .exclude(folder_id=folder_id)
        .values_list("name", flat=True)
    }
    if base_name.casefold() not in sibling_names:
        return base_name

    suffix_number = 2
    while True:
        suffix = f" ({suffix_number})"
        candidate = f"{base_name[: 80 - len(suffix)].rstrip()}{suffix}"
        if candidate.casefold() not in sibling_names:
            return candidate
        suffix_number += 1


def _apply_folder(user, operation):
    folder_id = operation["folder_id"]
    if Tombstone.objects.filter(
        user=user,
        entity_type=Tombstone.EntityType.FOLDER,
        entity_id=folder_id,
    ).exists():
        return {"status": "deleted", "revision": None}

    parent_id = operation["parent_folder_id"]
    parent = None
    if parent_id is not None:
        parent = Folder.objects.filter(user=user, folder_id=parent_id).first()
        if parent is None:
            return {"status": "invalid_parent", "revision": None}

    folder = (
        Folder.objects.select_for_update()
        .filter(user=user, folder_id=folder_id)
        .first()
    )
    if folder and parent is not None:
        ancestor = parent
        while ancestor is not None:
            if ancestor.folder_id == folder_id:
                return {
                    "status": "invalid_parent",
                    "revision": None,
                    "folder": _folder_payload(folder),
                }
            ancestor = ancestor.parent

    parent_key = parent.pk if parent else None
    name = _unique_folder_name(user, folder_id, parent_key, operation["name"])
    if folder is None:
        folder = Folder(user=user, folder_id=folder_id)
    elif folder.name == name and folder.parent_id == parent_key:
        return {
            "status": "applied",
            "revision": None,
            "name": folder.name,
            "updated_at": _isoformat(folder.updated_at),
        }

    folder.name = name
    folder.parent = parent
    folder.save()
    _append_change(user, SyncChange.EntityType.FOLDER, folder_id, SyncChange.Action.UPSERT)
    return {
        "status": "applied",
        "revision": None,
        "name": folder.name,
        "updated_at": _isoformat(folder.updated_at),
    }


def _apply_membership(user, operation):
    note_id = operation["note_id"]
    if Tombstone.objects.filter(
        user=user,
        entity_type=Tombstone.EntityType.NOTE,
        entity_id=note_id,
    ).exists():
        return {"status": "note_deleted", "revision": None}
    if not Note.objects.filter(user=user, note_id=note_id).exists():
        return {"status": "note_missing", "revision": None}

    folder_id = operation["folder_id"]
    folder = None
    if folder_id is not None:
        folder = Folder.objects.filter(user=user, folder_id=folder_id).first()
        if folder is None:
            return {"status": "folder_deleted", "revision": None}

    membership = (
        NoteFolderMembership.objects.select_for_update()
        .filter(user=user, note_id=note_id)
        .first()
    )
    if membership and membership.folder_id == (folder.id if folder else None):
        return {"status": "applied", "revision": None}
    if membership is None:
        membership = NoteFolderMembership(user=user, note_id=note_id)
    membership.folder = folder
    membership.save()
    _append_change(
        user,
        SyncChange.EntityType.MEMBERSHIP,
        note_id,
        SyncChange.Action.UPSERT,
    )
    return {"status": "applied", "revision": None}


def _apply_delete(user, operation):
    is_note = operation["type"] == "note.delete"
    is_folder = operation["type"] == "folder.delete"
    if is_folder:
        folder = (
            Folder.objects.select_for_update()
            .filter(user=user, folder_id=operation["entity_id"])
            .first()
        )
        if folder is not None:
            has_children = Folder.objects.filter(user=user, parent=folder).exists()
            has_members = NoteFolderMembership.objects.filter(
                user=user,
                folder=folder,
            ).exists()
            if has_children or has_members:
                return {
                    "status": "not_empty",
                    "revision": None,
                    "folder": _folder_payload(folder),
                }
        entity_type = Tombstone.EntityType.FOLDER
        sync_entity_type = SyncChange.EntityType.FOLDER
    else:
        entity_type = (
            Tombstone.EntityType.NOTE if is_note else Tombstone.EntityType.DOCUMENT
        )
        sync_entity_type = (
            SyncChange.EntityType.NOTE if is_note else SyncChange.EntityType.DOCUMENT
        )
    entity_id = operation["entity_id"]

    tombstone, created = Tombstone.objects.get_or_create(
        user=user,
        entity_type=entity_type,
        entity_id=entity_id,
    )
    if not created:
        return {"status": "already_deleted", "revision": None}

    if is_note:
        membership = NoteFolderMembership.objects.filter(
            user=user,
            note_id=entity_id,
        ).first()
        if membership:
            membership.delete()
            _append_change(
                user,
                SyncChange.EntityType.MEMBERSHIP,
                entity_id,
                SyncChange.Action.DELETE,
            )
        Note.objects.filter(user=user, note_id=entity_id).delete()
    elif is_folder:
        Folder.objects.filter(user=user, folder_id=entity_id).delete()
    _append_change(user, sync_entity_type, entity_id, SyncChange.Action.DELETE)
    return {"status": "deleted", "revision": None}


def _process_operation(user, operation):
    operation_id = operation["operation_id"]
    with transaction.atomic():
        state, _ = SyncState.objects.get_or_create(user=user)
        SyncState.objects.select_for_update().get(pk=state.pk)
        receipt, created = SyncOperation.objects.get_or_create(
            user=user,
            operation_id=operation_id,
            defaults={"result": {"status": "pending"}},
        )
        if not created:
            return {
                "operation_id": str(operation_id),
                **receipt.result,
                "replayed": True,
            }

        if operation["type"] == "progress.upsert":
            result = _apply_progress(user, operation)
        elif operation["type"] == "note.upsert":
            result = _apply_note(user, operation)
        elif operation["type"] == "folder.upsert":
            result = _apply_folder(user, operation)
        elif operation["type"] == "membership.set":
            result = _apply_membership(user, operation)
        else:
            result = _apply_delete(user, operation)

        receipt.result = result
        receipt.save(update_fields=("result",))
        return {"operation_id": str(operation_id), **result, "replayed": False}


def _progress_payload(progress):
    return {
        "document_id": str(progress.document_id),
        "version_id": str(progress.version_id),
        "position_kind": progress.position_kind,
        "position_value": progress.position_value,
        "client_updated_at": _isoformat(progress.client_updated_at),
        "updated_at": _isoformat(progress.updated_at),
    }


def _note_payload(note):
    anchor = None
    if note.anchor_kind:
        anchor = {
            "kind": note.anchor_kind,
            "start": note.anchor_start,
            "end": note.anchor_end,
        }
        if note.anchor_page is not None:
            anchor["page"] = note.anchor_page
    return {
        "note_id": str(note.note_id),
        "title": note.title,
        "document_id": str(note.document_id) if note.document_id else None,
        "version_id": str(note.version_id) if note.version_id else None,
        "content_format": note.content_format,
        "content_markdown": note.content_markdown,
        "anchor": anchor,
        "revision": note.revision,
        "client_updated_at": _isoformat(note.client_updated_at),
        "updated_at": _isoformat(note.updated_at),
    }


def _membership_payload(membership):
    return {
        "note_id": str(membership.note_id),
        "folder_id": str(membership.folder.folder_id) if membership.folder_id else None,
        "updated_at": _isoformat(membership.updated_at),
    }


def _tombstone_payload(tombstone):
    return {
        "entity_type": tombstone.entity_type,
        "entity_id": str(tombstone.entity_id),
        "deleted_at": _isoformat(tombstone.deleted_at),
    }


class SyncPushView(APIView):
    permission_classes = [IsAuthenticated]

    def post(self, request):
        serializer = SyncPushSerializer(data=request.data)
        serializer.is_valid(raise_exception=True)
        results = [
            _process_operation(request.user, operation)
            for operation in serializer.validated_data["operations"]
        ]
        return Response({"results": results})


class SyncPullView(APIView):
    permission_classes = [IsAuthenticated]

    def get(self, request):
        try:
            cursor = int(request.query_params.get("cursor", "0"))
            limit = int(request.query_params.get("limit", "100"))
        except ValueError:
            return Response(
                {"detail": "cursor and limit must be integers."},
                status=status.HTTP_400_BAD_REQUEST,
            )
        if cursor < 0 or not 1 <= limit <= 500:
            return Response(
                {"detail": "cursor must be non-negative and limit must be 1..500."},
                status=status.HTTP_400_BAD_REQUEST,
            )

        events = list(
            SyncChange.objects.filter(user=request.user, sequence__gt=cursor)
            .order_by("sequence")[: limit + 1]
        )
        has_more = len(events) > limit
        page = events[:limit]
        next_cursor = page[-1].sequence if page else cursor

        latest_by_entity = {}
        for event in page:
            latest_by_entity[(event.entity_type, event.entity_id)] = event

        changes = []
        for event in sorted(latest_by_entity.values(), key=lambda item: item.sequence):
            change = {
                "sequence": event.sequence,
                "entity_type": event.entity_type,
                "entity_id": str(event.entity_id),
                "action": event.action,
                "data": None,
            }
            if event.action == SyncChange.Action.DELETE:
                if event.entity_type == SyncChange.EntityType.MEMBERSHIP:
                    tombstone = Tombstone.objects.filter(
                        user=request.user,
                        entity_type=Tombstone.EntityType.NOTE,
                        entity_id=event.entity_id,
                    ).first()
                    change["data"] = {
                        "entity_type": "membership",
                        "entity_id": str(event.entity_id),
                        "deleted_at": _isoformat(
                            tombstone.deleted_at if tombstone else event.created_at
                        ),
                    }
                else:
                    tombstone = Tombstone.objects.filter(
                        user=request.user,
                        entity_type=event.entity_type,
                        entity_id=event.entity_id,
                    ).first()
                    if tombstone:
                        change["data"] = _tombstone_payload(tombstone)
            elif event.entity_type == SyncChange.EntityType.PROGRESS:
                progress = ReadingProgress.objects.filter(
                    user=request.user,
                    id=event.entity_id,
                ).first()
                if progress:
                    change["data"] = _progress_payload(progress)
            elif event.entity_type == SyncChange.EntityType.NOTE:
                note = Note.objects.filter(
                    user=request.user,
                    note_id=event.entity_id,
                ).first()
                if note:
                    change["data"] = _note_payload(note)
            elif event.entity_type == SyncChange.EntityType.FOLDER:
                folder = Folder.objects.filter(
                    user=request.user,
                    folder_id=event.entity_id,
                ).first()
                if folder:
                    change["data"] = _folder_payload(folder)
            elif event.entity_type == SyncChange.EntityType.MEMBERSHIP:
                membership = NoteFolderMembership.objects.filter(
                    user=request.user,
                    note_id=event.entity_id,
                ).first()
                if membership:
                    change["data"] = _membership_payload(membership)

            changes.append(change)

        return Response(
            {
                "changes": changes,
                "next_cursor": next_cursor,
                "has_more": has_more,
            }
        )
