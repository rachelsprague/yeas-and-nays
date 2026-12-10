import importlib.util
from pathlib import Path

from yan import text

# The commit job's data check, a standalone script with its own copy of the pattern.
_spec = importlib.util.spec_from_file_location(
    "check_data_artifact", Path(__file__).resolve().parent.parent / "scripts" / "check_data_artifact.py")
check_data_artifact = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(check_data_artifact)


def test_the_artifact_check_uses_the_same_one_line_rule():
    assert check_data_artifact.NOT_ONE_LINE.pattern == text.NOT_ONE_LINE.pattern


def test_the_bot_and_exporter_use_the_shared_rule():
    from yan.bot import laws
    from yan.export import json_export

    assert laws.NOT_ONE_LINE is text.NOT_ONE_LINE
    assert json_export.NOT_ONE_LINE_RUN.pattern == text.NOT_ONE_LINE_CHARS + "+"
