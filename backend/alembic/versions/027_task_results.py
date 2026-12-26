"""Keep task results separate from the original brief and files."""

import sqlalchemy as sa

from alembic import op

revision = "027_results"
down_revision = "026"
branch_labels = None
depends_on = None


def upgrade() -> None:
    op.add_column("tasks", sa.Column("result_text", sa.Text(), nullable=True))
    op.add_column(
        "attachments",
        sa.Column("is_result", sa.Boolean(), nullable=False, server_default=sa.false()),
    )


def downgrade() -> None:
    op.drop_column("attachments", "is_result")
    op.drop_column("tasks", "result_text")
