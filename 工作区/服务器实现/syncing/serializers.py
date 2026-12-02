from collections.abc import Mapping

from rest_framework import serializers


class StrictSerializer(serializers.Serializer):
    def to_internal_value(self, data):
        if isinstance(data, Mapping):
            unknown = set(data) - set(self.fields)
            if unknown:
                raise serializers.ValidationError(
                    {"unknown_fields": sorted(str(field) for field in unknown)}
                )
        return super().to_internal_value(data)


class AnchorSerializer(StrictSerializer):
    kind = serializers.ChoiceField(choices=("page", "offset", "block"))
    start = serializers.IntegerField(min_value=0)
    end = serializers.IntegerField(min_value=1)
    page = serializers.IntegerField(min_value=1, required=False)

    def validate(self, attrs):
        if attrs["end"] <= attrs["start"]:
            raise serializers.ValidationError({"end": "Must be greater than start."})
        if attrs["kind"] == "page" and "page" not in attrs:
            raise serializers.ValidationError({"page": "A page number is required."})
        if attrs["kind"] != "page" and "page" in attrs:
            raise serializers.ValidationError({"page": "Only page anchors accept page."})
        return attrs


class ProgressOperationSerializer(StrictSerializer):
    operation_id = serializers.UUIDField()
    type = serializers.ChoiceField(choices=("progress.upsert",))
    document_id = serializers.UUIDField()
    version_id = serializers.UUIDField()
    position_kind = serializers.ChoiceField(choices=("page", "offset", "block"))
    position_value = serializers.IntegerField(min_value=0)
    client_updated_at = serializers.DateTimeField()


class NoteOperationSerializer(StrictSerializer):
    operation_id = serializers.UUIDField()
    type = serializers.ChoiceField(choices=("note.upsert",))
    note_id = serializers.UUIDField()
    title = serializers.CharField(max_length=120, required=False, allow_blank=True)
    document_id = serializers.UUIDField(required=False, allow_null=True)
    version_id = serializers.UUIDField(required=False, allow_null=True)
    content_format = serializers.ChoiceField(choices=("markdown",))
    content_markdown = serializers.CharField(
        max_length=100_000,
        allow_blank=True,
        trim_whitespace=False,
    )
    base_revision = serializers.IntegerField(min_value=0)
    client_updated_at = serializers.DateTimeField()
    anchor = AnchorSerializer(required=True, allow_null=True)


class FolderOperationSerializer(StrictSerializer):
    operation_id = serializers.UUIDField()
    type = serializers.ChoiceField(choices=("folder.upsert",))
    folder_id = serializers.UUIDField()
    name = serializers.CharField(max_length=80, allow_blank=False)
    parent_folder_id = serializers.UUIDField(required=True, allow_null=True)

    def validate_name(self, value):
        normalized = value.strip()
        if not normalized:
            raise serializers.ValidationError("Folder name must not be blank.")
        return normalized


class MembershipOperationSerializer(StrictSerializer):
    operation_id = serializers.UUIDField()
    type = serializers.ChoiceField(choices=("membership.set",))
    note_id = serializers.UUIDField()
    folder_id = serializers.UUIDField(required=True, allow_null=True)


class DeleteOperationSerializer(StrictSerializer):
    operation_id = serializers.UUIDField()
    type = serializers.ChoiceField(
        choices=("note.delete", "document.delete", "folder.delete")
    )
    entity_id = serializers.UUIDField()


class SyncPushSerializer(StrictSerializer):
    operations = serializers.ListField(
        child=serializers.DictField(),
        min_length=1,
        max_length=100,
    )

    def validate_operations(self, operations):
        serializers_by_type = {
            "progress.upsert": ProgressOperationSerializer,
            "note.upsert": NoteOperationSerializer,
            "folder.upsert": FolderOperationSerializer,
            "membership.set": MembershipOperationSerializer,
            "note.delete": DeleteOperationSerializer,
            "document.delete": DeleteOperationSerializer,
            "folder.delete": DeleteOperationSerializer,
        }
        validated = []
        errors = []

        for index, operation in enumerate(operations):
            operation_type = operation.get("type")
            serializer_class = (
                serializers_by_type.get(operation_type)
                if isinstance(operation_type, str)
                else None
            )
            if serializer_class is None:
                errors.append({index: {"type": "Unsupported operation type."}})
                continue

            serializer = serializer_class(data=operation)
            if serializer.is_valid():
                validated.append(serializer.validated_data)
            else:
                errors.append({index: serializer.errors})

        if errors:
            raise serializers.ValidationError(errors)
        return validated
