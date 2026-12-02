from django.urls import path

from .views import SyncPullView, SyncPushView

app_name = "syncing"

urlpatterns = [
    path("push/", SyncPushView.as_view(), name="push"),
    path("pull/", SyncPullView.as_view(), name="pull"),
]
