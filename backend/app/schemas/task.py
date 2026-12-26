from datetime import datetime
from typing import Annotated, Any
from uuid import UUID

from pydantic import (
    AfterValidator,
    AwareDatetime,
    BaseModel,
    Field,
    FiniteFloat,
    StringConstraints,
    field_validator,
)

from app.models.task import TaskPriority


def _as_str(value: Any) -> str:
    return str(value) if value is not None else value


class StatusOut(BaseModel):
    id: str
    name: str
    color: str
    position: float
    is_done: bool
    project_id: str | None = None

    model_config = {"from_attributes": True}

    @field_validator("id", "project_id", mode="before")
    @classmethod
    def coerce_id(cls, value: Any) -> str | None:
        if value is None:
            return None
        return _as_str(value)


class LabelOut(BaseModel):
    id: str
    name: str
    color: str

    model_config = {"from_attributes": True}

    @field_validator("id", mode="before")
    @classmethod
    def coerce_id(cls, value: Any) -> str:
        return _as_str(value)


class UserBrief(BaseModel):
    id: str
    name: str
    avatar_url: str | None


class ChecklistItemOut(BaseModel):
    id: str
    title: str
    is_done: bool
    position: float

    model_config = {"from_attributes": True}

    @field_validator("id", mode="before")
    @classmethod
    def coerce_id(cls, value: Any) -> str:
        return _as_str(value)


class AttachmentOut(BaseModel):
    id: str
    filename: str
    content_type: str
    size_bytes: int
    is_image: bool
    url: str
    preview_url: str | None = None
    created_at: datetime

    model_config = {"from_attributes": True}

    @field_validator("id", mode="before")
    @classmethod
    def coerce_id(cls, value: Any) -> str:
        return _as_str(value)


class TaskOut(BaseModel):
    id: str
    project_id: str | None = None
    parent_id: str | None = None
    title: str
    description: str | None
    status_id: str
    status: StatusOut | None = None
    priority: TaskPriority
    author_id: str
    author: UserBrief | None = None
    due_date: datetime | None
    closed_at: datetime | None
    status_entered_at: datetime
    archived_at: datetime | None = None
    position: float
    created_at: datetime
    updated_at: datetime
    assignees: list[UserBrief] = []
    labels: list[LabelOut] = []
    checklist_items: list[ChecklistItemOut] = []
    checklist_done: int = 0
    checklist_total: int = 0
    comment_count: int = 0
    subtask_total: int = 0
    subtask_done: int = 0
    attachments: list[AttachmentOut] = []
    result_text: str | None = None
    result_attachments: list[AttachmentOut] = []
    # «Застряла» (rhythm check-in). None when the task is not blocked.
    blocked_at: datetime | None = None
    blocked_reason: str | None = None
    blocked_by: UserBrief | None = None


TaskTitle = Annotated[str, StringConstraints(strip_whitespace=True, min_length=1, max_length=500)]
# Keep the original display order and create one membership per person.
AssigneeIds = Annotated[
    list[UUID], Field(min_length=1), AfterValidator(lambda ids: list(dict.fromkeys(ids)))
]


class TaskCreate(BaseModel):
    request_id: str | None = Field(default=None, min_length=16, max_length=80)
    title: TaskTitle
    status_id: UUID
    project_id: UUID | None = None
    parent_id: UUID | None = None
    priority: TaskPriority = TaskPriority.medium
    description: str | None = None
    due_date: AwareDatetime | None = None
    assignee_ids: AssigneeIds
    label_names: list[str] = []


class TaskUpdate(BaseModel):
    expected_updated_at: AwareDatetime | None = None
    result_text: str | None = Field(default=None, max_length=10000)
    title: TaskTitle | None = None
    description: str | None = None
    status_id: UUID | None = None
    priority: TaskPriority | None = None
    due_date: AwareDatetime | None = None
    position: FiniteFloat | None = None
    assignee_ids: AssigneeIds | None = None
    label_names: list[str] | None = None
    project_id: UUID | None = None
    parent_id: UUID | None = None
    archived: bool | None = None


class TaskMove(BaseModel):
    expected_updated_at: AwareDatetime | None = None
    status_id: UUID
    position: FiniteFloat


class ChecklistCreate(BaseModel):
    title: str = Field(min_length=1, max_length=500)


class ChecklistUpdate(BaseModel):
    title: str | None = None
    is_done: bool | None = None
    position: float | None = None


class CommentCreate(BaseModel):
    body: str = Field(min_length=1)
    mention_user_ids: list[UUID] = []


class CommentOut(BaseModel):
    id: str
    body: str
    author: UserBrief
    created_at: datetime
    mentions: list[str] = []

    model_config = {"from_attributes": True}


class ActivityOut(BaseModel):
    id: str
    action: str
    field: str | None = None
    old_value: str | None = None
    new_value: str | None = None
    old_label: str | None = None
    new_label: str | None = None
    summary: str
    user: UserBrief
    created_at: datetime
