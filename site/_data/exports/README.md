# Exported files

The files in `data/out/`, for the `/data/` page: what each one holds and
each field in it. One file here per export, so a PR that adds an export adds
a file instead of editing the same lines as every other. Jekyll skips this
README. Every other file here is a `.yml`: the build fails on any other
file (Jekyll would read a `.yaml` or `.json` file too, but the data checks
wouldn't), and on a folder with no export files.

`site/test/data_test.rb` (`make datatest`) checks these files against the
exported files both ways: every field in the data is listed here, every
field listed here is in the data, and each value has the type given. So a
field added to the export (`src/yan/export/`: `json_export.py` and the
modules it builds each file's contents with) needs a line
here before the next data run, and a new export needs a file.

Name the file after its `id`. Each file gets its own section on `/data/`
(`site/_includes/export_file.html`), in `order`, lowest first, so a new
export doesn't edit `site/data/index.html`.

```yaml
path: votes.json            # the file's path under data/out/
id: votes                   # the file name, and the section's anchor on /data/
order: 10                   # place on /data/, lowest first; a whole number no other file has
heading: Votes              # the section's heading on /data/
title: Votes                # its line in the list of files at the top of /data/
about: Every roll call vote on the site, newest first.
example: votes/h119-1-0042.json   # optional: for a folder of files, one to link
pending: true               # optional: see below
fields:
  - name: votes[].vote_id
    type: string
    about: The vote's ID.
```

The build fails, naming the file, when `id` isn't the file name, `order`
isn't a whole number or is the same as another file's, or there's no
`heading`
(`site/_plugins/exports.rb`). Orders go in steps of 10, so a new export can
go between two without renumbering others.

## Fields

Field names are paths: `votes[].vote_id` is the vote_id of each entry in
the votes list; `{...}` stands for a key that varies, such as a member's
bioguide ID. A list's items are listed only when they're objects.

- **type:** string, integer, number, boolean, object or list, plus
  ` or null` when the value can be null. Dates are strings, YYYY-MM-DD.
- **optional:** true for a field that only some entries have (it may be
  missing from the data altogether). Fields under a list or map are checked
  only when the list or map has entries.
- **same_as:** the field has the same fields as the one named (file and
  path).

## Pending

`pending: true` marks a file the export writes but `data/out/` won't have
until the first data run after the change merges; the check skips the file
until it's there (in the field check and the file list), then checks it in
full. Remove the flag once the file is in `data/out/`.
