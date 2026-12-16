"""Allow one time-limited mobile registration after explicit profile consent."""

import sqlalchemy as sa
from alembic import op

revision = "028a"
down_revision = "028"
branch_labels = None
depends_on = None


def upgrade() -> None:
    op.add_column(
        "refresh_tokens", sa.Column("push_consent_until", sa.DateTime(timezone=True), nullable=True)
    )


def downgrade() -> None:
    op.drop_column("refresh_tokens", "push_consent_until")
