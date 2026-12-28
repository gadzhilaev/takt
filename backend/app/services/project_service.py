import uuid

from sqlalchemy import Select, delete, func, select
from sqlalchemy.ext.asyncio import AsyncSession
from sqlalchemy.orm import selectinload

from app.models.platform import ProjectRestriction
from app.models.project import Project, ProjectMember, ProjectMemberRole
from app.models.task import Task
from app.models.team import TaskStatus
from app.models.user import PLATFORM_ROLE_RANK, PlatformRole, User
from app.services.bootstrap import DEFAULT_STATUSES

TEMPLATE_NAMES = {
    "agency": ("Бриф", "В работе", "На согласовании", "Сдано"),
    "education": ("Запланировано", "Подготовка", "На проверке", "Выполнено"),
}

DEFAULT_STATUS_TEMPLATE = [
    ("К выполнению", "#607FA4", 0, False),
    ("В работе", "#347FA4", 1, False),
    ("На проверке", "#9062B8", 2, False),
    ("Готово", "#398A62", 3, True),
]


async def get_project(db: AsyncSession, project_id: uuid.UUID) -> Project | None:
    q = select(Project).options(selectinload(Project.members)).where(Project.id == project_id)
    return (await db.execute(q)).scalar_one_or_none()


def _can_view_restricted(user: User) -> bool:
    role = user.platform_role or PlatformRole.none
    return PLATFORM_ROLE_RANK.get(role, 0) >= PLATFORM_ROLE_RANK[PlatformRole.admin]


def visible_project_ids(user: User, *, include_archived: bool = False) -> Select:
    """Shared scope for workspace, boards and column lists. Membership is mandatory."""
    query = (
        select(Project.id)
        .join(ProjectMember, ProjectMember.project_id == Project.id)
        .where(ProjectMember.user_id == user.id)
    )
    if not include_archived:
        query = query.where(Project.is_archived.is_(False))
    if not _can_view_restricted(user):
        restricted = select(ProjectRestriction.id).where(
            ProjectRestriction.project_id == Project.id,
            ProjectRestriction.active.is_(True),
        )
        query = query.where(~restricted.exists())
    return query


async def list_projects_for_user(
    db: AsyncSession, user: User, *, include_archived: bool = False
) -> list[Project]:
    """Только проекты, где пользователь — участник (в т.ч. для legacy UserRole.admin).

    Обзор всех проектов платформы — через `/api/v1/platform/projects`, не workspace.
    """
    scope = visible_project_ids(user, include_archived=include_archived)
    membership = (
        select(Project)
        .where(Project.id.in_(scope))
        .options(selectinload(Project.members))
        .order_by(Project.is_default.desc(), Project.name.asc(), Project.id)
    )
    return list((await db.execute(membership)).scalars().unique().all())


async def user_project_role(
    db: AsyncSession, user: User, project_id: uuid.UUID
) -> ProjectMemberRole | None:
    project = await db.get(Project, project_id)
    if project is None:
        return None
    row = await db.scalar(
        select(ProjectMember.role).where(
            ProjectMember.project_id == project_id,
            ProjectMember.user_id == user.id,
        )
    )
    return row


async def ensure_project_access(
    db: AsyncSession,
    user: User,
    project_id: uuid.UUID,
    *,
    min_role: ProjectMemberRole = ProjectMemberRole.viewer,
) -> ProjectMemberRole:
    membership = select(ProjectMember.role).where(
        ProjectMember.project_id == project_id, ProjectMember.user_id == user.id
    )
    restriction = select(ProjectRestriction.id).where(
        ProjectRestriction.project_id == project_id, ProjectRestriction.active.is_(True)
    )
    # A single snapshot decides both membership and platform restrictions.
    role, restricted = (
        await db.execute(select(membership.scalar_subquery(), restriction.exists()))
    ).one()
    if restricted and not _can_view_restricted(user):
        raise PermissionError("project_restricted")
    if role is None:
        raise PermissionError("no_access")
    order = {
        ProjectMemberRole.viewer: 0,
        ProjectMemberRole.member: 1,
        ProjectMemberRole.admin: 2,
    }
    if order[role] < order[min_role]:
        raise PermissionError("forbidden")
    return role


class ProjectMemberRoleError(Exception):
    def __init__(self, code: str, message: str, status_code: int):
        self.code = code
        self.message = message
        self.status_code = status_code
        super().__init__(message)


async def change_member_role(
    db: AsyncSession,
    *,
    project_id: uuid.UUID,
    target_user_id: uuid.UUID,
    actor: User,
    role: ProjectMemberRole,
    expected_role: ProjectMemberRole,
) -> None:
    # Serialize role changes per project so two admins cannot both demote the last admin.
    try:
        await ensure_project_access(db, actor, project_id, min_role=ProjectMemberRole.admin)
    except PermissionError as exc:
        raise ProjectMemberRoleError(
            "forbidden", "Нужны права администратора проекта", 403
        ) from exc
    project = await db.scalar(select(Project).where(Project.id == project_id).with_for_update())
    if project is None:
        raise ProjectMemberRoleError("not_found", "Проект не найден", 404)
    try:
        await ensure_project_access(db, actor, project_id, min_role=ProjectMemberRole.admin)
    except PermissionError as exc:
        raise ProjectMemberRoleError(
            "forbidden", "Нужны права администратора проекта", 403
        ) from exc

    if target_user_id == actor.id:
        raise ProjectMemberRoleError("self", "Нельзя менять свою роль", 400)
    target = await db.scalar(
        select(ProjectMember).where(
            ProjectMember.project_id == project_id,
            ProjectMember.user_id == target_user_id,
        )
    )
    if target is None:
        raise ProjectMemberRoleError("not_found", "Участник не найден", 404)
    if target.role != expected_role:
        raise ProjectMemberRoleError("stale_role", "Роль участника уже изменилась", 409)
    if target.role == ProjectMemberRole.admin and role != ProjectMemberRole.admin:
        admins = await db.scalar(
            select(func.count()).select_from(ProjectMember).where(
                ProjectMember.project_id == project_id,
                ProjectMember.role == ProjectMemberRole.admin,
            )
        )
        if (admins or 0) <= 1:
            raise ProjectMemberRoleError(
                "last_admin", "Нельзя понизить последнего администратора", 400
            )
    target.role = role


async def create_project(
    db: AsyncSession,
    *,
    name: str,
    description: str | None,
    color: str,
    icon: str,
    creator: User,
    member_ids: list[uuid.UUID] | None = None,
    template: str = "default",
) -> Project:
    from app.core.config import get_settings

    settings = get_settings()
    name_clean = name.strip()
    desc = description or ""
    is_demo = (
        name_clean.startswith("[E2E]")
        or "[demo-workspace]" in desc.lower()
        or (
            bool(settings.DEMO_USER_EMAIL)
            and creator.email.lower() == settings.DEMO_USER_EMAIL.lower()
        )
    )
    project = Project(
        name=name_clean,
        description=description,
        color=color or "#4f46e5",
        icon=icon or "folder",
        is_default=False,
        is_archived=False,
        is_demo=is_demo,
        # New projects start with the daily check-in on (existing ones were migrated off).
        rhythm_enabled=True,
    )
    db.add(project)
    await db.flush()
    names = TEMPLATE_NAMES.get(template)
    for pos, (sname, scolor, p, is_done) in enumerate(DEFAULT_STATUS_TEMPLATE):
        db.add(
            TaskStatus(
                project_id=project.id,
                name=names[pos] if names else sname,
                color=scolor,
                position=float(pos),
                is_done=is_done,
            )
        )
    db.add(
        ProjectMember(
            project_id=project.id,
            user_id=creator.id,
            role=ProjectMemberRole.admin,
        )
    )
    for uid in member_ids or []:
        if uid == creator.id:
            continue
        db.add(
            ProjectMember(
                project_id=project.id,
                user_id=uid,
                role=ProjectMemberRole.member,
            )
        )
    await db.flush()
    return await get_project(db, project.id)  # type: ignore[return-value]


async def delete_project(db: AsyncSession, *, project_id: uuid.UUID, actor: User) -> list:
    """Hard-delete project and cascaded tasks/columns. Admin only; not default inbox.

    Returns attachment folders to remove **after** the caller commits.
    """
    await ensure_project_access(db, actor, project_id, min_role=ProjectMemberRole.admin)
    project = await get_project(db, project_id)
    if not project:
        raise LookupError("not_found")
    if project.is_default:
        raise PermissionError("default_project")
    from app.services.attachment_service import project_attachment_dirs

    file_dirs = await project_attachment_dirs(db, project_id)
    await db.execute(delete(Project).where(Project.id == project_id))
    return file_dirs


def progress_counts(total: int, done: int) -> dict[str, int]:
    return {"total": total, "done": done, "percent": round((done / total) * 100) if total else 0}


async def progress_by_project(
    db: AsyncSession, project_ids: list[uuid.UUID]
) -> dict[uuid.UUID, dict[str, int]]:
    if not project_ids:
        return {}
    rows = await db.execute(
        select(
            Task.project_id,
            func.count(),
            func.count().filter(TaskStatus.is_done.is_(True)),
        )
        .join(TaskStatus, Task.status_id == TaskStatus.id)
        .where(
            Task.project_id.in_(project_ids),
            Task.deleted_at.is_(None),
            Task.archived_at.is_(None),
            Task.parent_id.is_(None),
        )
        .group_by(Task.project_id)
    )
    progress = {pid: {"total": 0, "done": 0, "percent": 0} for pid in project_ids}
    for pid, total, done in rows:
        progress[pid] = progress_counts(total, done)
    return progress


async def project_progress(db: AsyncSession, project_id: uuid.UUID) -> dict:
    return (await progress_by_project(db, [project_id]))[project_id]


async def seed_statuses_for_legacy(db: AsyncSession) -> None:
    """Ensure DEFAULT_STATUSES import stays referenced for tests."""
    _ = DEFAULT_STATUSES
