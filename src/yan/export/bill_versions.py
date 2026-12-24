"""Bill version files (bills/{bill_id}.json): for a bill or resolution whose chambers
had differences to resolve, each official text version and each CRS summary of a
version, oldest first, so its page can show how the measure changed. Called by
yan.export.json_export.run.

Only measures with a step to resolve differences (bill_milestones `differences` or
`differences_resolved`) get a file: when both chambers passed the same text there is
nothing to compare. Everything shown comes from Congress.gov and the Congressional
Research Service as published; nothing here describes a change in our own words.
"""

from collections import defaultdict

from yan.export import summary_html

# The bill_milestones steps that mean the chambers' versions differed.
DIFFERENCES_MILESTONES = ("differences", "differences_resolved")


def bill_versions_documents(text_versions: list[dict], summaries: list[dict]) -> dict[str, dict]:
    """bill_id -> its file's document, for every bill in either list. Rows come from the
    bill_text_versions and bill_version_summaries marts, in any order. A summary the
    previous one repeats word for word is listed with no text (`same_as_previous`), so
    the page doesn't show it twice; one whose HTML cleans to nothing has none either."""
    texts, crs = defaultdict(list), defaultdict(list)
    for row in sorted(text_versions, key=lambda r: (r["bill_id"], r["version_order"])):
        texts[row["bill_id"]].append({
            "version": row["version_type"],
            "date": row["version_date"],
            "text_url": row["text_url"],
            "pdf_url": row["pdf_url"],
        })
    for row in sorted(summaries, key=lambda r: (r["bill_id"], r["summary_order"])):
        repeated = bool(row["same_as_previous"])
        crs[row["bill_id"]].append({
            "version": row["action_desc"],
            "version_code": row["version_code"],
            "date": row["action_date"],
            "same_as_previous": repeated,
            "html": None if repeated else summary_html.clean(row["summary_html"]),
        })
    return {
        bill_id: {"bill_id": bill_id, "text_versions": texts.get(bill_id, []), "summaries": crs.get(bill_id, [])}
        for bill_id in sorted(set(texts) | set(crs))
    }
