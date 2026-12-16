"""Assignment and completion notifications per registered destination."""

import sqlalchemy as sa
from alembic import op

revision = "029"
down_revision = "028a"
branch_labels = None
depends_on = None


def upgrade() -> None:
    op.create_table(
        "task_deliveries",
        sa.Column("id", sa.Uuid(), primary_key=True),
        sa.Column(
            "notification_id",
            sa.Uuid(),
            sa.ForeignKey("notifications.id", ondelete="CASCADE"),
            nullable=False,
        ),
        sa.Column("destination_id", sa.Uuid(), nullable=False),
        sa.Column("channel", sa.String(8), nullable=False),
        sa.Column("status", sa.String(16), nullable=False),
        sa.Column("attempts", sa.Integer(), nullable=False),
        sa.Column("next_at", sa.DateTime(timezone=True)),
        sa.UniqueConstraint("notification_id", "channel", "destination_id", name="uq_task_target"),
    )
    op.create_index("ix_task_deliveries_next_at", "task_deliveries", ["next_at"])


def downgrade() -> None:
    op.drop_table("task_deliveries")
