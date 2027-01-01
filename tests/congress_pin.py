"""Pin the Congress in session for tests whose fixtures are real files from one Congress.

yan.config.CONGRESS moves up every two years. Tests built from 119th Congress files
(dated 2025-2026) pin CONGRESS to 119 here, with the constants derived from it at
import, so the next switch doesn't mean rewriting their fixtures.
"""

from yan.export import committees, json_export
from yan.ingest import committee_meetings, floor, senate_confirmations_backfill


def pin_congress(monkeypatch, congress: int) -> None:
    floor_congresses = (str(congress - 1), str(congress), str(congress + 1))
    monkeypatch.setattr(floor, "CONGRESS", congress)
    monkeypatch.setattr(floor, "FLOOR_CONGRESSES", floor_congresses)
    monkeypatch.setattr(floor, "FLOOR_CONGRESSES_TEXT",
                        f"{floor.ordinal(congress - 1)}, {floor.ordinal(congress)} or "
                        f"{floor.ordinal(congress + 1)} Congress")
    monkeypatch.setattr(senate_confirmations_backfill, "FLOOR_CONGRESSES", floor_congresses)
    monkeypatch.setattr(committee_meetings, "CONGRESS", congress)
    monkeypatch.setattr(committee_meetings, "MEETINGS_CONGRESSES", (congress, congress + 1))
    monkeypatch.setattr(committees, "CONGRESS", congress)
    monkeypatch.setattr(json_export, "CONGRESS", congress)
