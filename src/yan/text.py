"""Text rules shared by the exporter and the bot."""

import re

# Line breaks, other control characters and bidirectional overrides; a no-break space is fine.
# The artifact check (scripts/check_data_artifact.py) is standalone and keeps its own copy of
# this character class; tests/test_text.py fails if the two differ.
NOT_ONE_LINE_CHARS = "[\\x00-\\x1f\\x7f-\\x9f\\u2028\\u2029\\u202a-\\u202e\\u2066-\\u2069]"
NOT_ONE_LINE = re.compile(NOT_ONE_LINE_CHARS)
