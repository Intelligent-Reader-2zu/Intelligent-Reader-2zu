from django.db import migrations, models


class Migration(migrations.Migration):
    dependencies = [
        ("syncing", "0001_initial"),
    ]

    operations = [
        migrations.AddField(
            model_name="note",
            name="title",
            field=models.CharField(blank=True, default="", max_length=120),
        ),
        migrations.AlterField(
            model_name="note",
            name="document_id",
            field=models.UUIDField(blank=True, null=True),
        ),
        migrations.AlterField(
            model_name="note",
            name="version_id",
            field=models.UUIDField(blank=True, null=True),
        ),
    ]
