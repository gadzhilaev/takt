"""Join task results and notifications without changing either migration history."""

revision = "030"
down_revision = ("029", "027_results")
branch_labels = None
depends_on = None


def upgrade() -> None:
    pass


def downgrade() -> None:
    pass
