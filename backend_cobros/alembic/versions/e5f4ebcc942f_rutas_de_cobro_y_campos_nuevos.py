"""rutas de cobro y campos nuevos

Revision ID: e5f4ebcc942f
Revises: f80aa936d8c9
Create Date: 2026-12-15 19:13:21.428181

"""
from typing import Sequence, Union

from alembic import op
import sqlalchemy as sa


# revision identifiers, used by Alembic.
revision: str = 'e5f4ebcc942f'
down_revision: Union[str, Sequence[str], None] = 'f80aa936d8c9'
branch_labels: Union[str, Sequence[str], None] = None
depends_on: Union[str, Sequence[str], None] = None


def upgrade() -> None:
    """Upgrade schema."""
    pass


def downgrade() -> None:
    """Downgrade schema."""
    pass
