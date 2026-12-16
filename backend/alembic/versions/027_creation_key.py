"""Remember the scoped request identity independently of the submitted task fields."""
import sqlalchemy as sa
from alembic import op

revision = "027"
down_revision = "026"
branch_labels = None
depends_on = None


def upgrade() -> None:
    op.add_column("tasks", sa.Column("creation_key", sa.Uuid(), nullable=True))
    op.create_index("ix_tasks_creation_key", "tasks", ["creation_key"], unique=True)


def downgrade() -> None:
    op.drop_index("ix_tasks_creation_key", table_name="tasks")
    op.drop_column("tasks", "creation_key")
