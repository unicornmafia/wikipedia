#!/usr/bin/env python3
"""Filter a Wikimedia table dump (enwiki-*-TABLE.sql.gz, already gunzipped on stdin)
so it loads into the tables MediaWiki created.

- Drops the dump's DROP/CREATE TABLE (our table already exists, with MediaWiki's schema,
  and may have been recreated on the NAS drive with DATA DIRECTORY).
- Rewrites "INSERT INTO `t` VALUES" to name the columns, because the dump's column
  order can differ from MediaWiki's (e.g. pagelinks).
- Turns unique/foreign key checks off and commits every 20 INSERTs (~20 MB), so a
  failure loses little and the undo log stays small.

Usage: zcat enwiki-...-pagelinks.sql.gz | sqlfilter.py | mariadb wiki
"""
import re, sys

inp = sys.stdin.buffer
out = sys.stdout.buffer
out.write(b"SET unique_checks=0; SET foreign_key_checks=0; SET autocommit=0;\n")

cols = None
table = None
skipping_ddl = False
n = 0
in_insert = False
for line in inp:
    if line.startswith(b"DROP TABLE"):
        continue
    if line.startswith(b"CREATE TABLE"):
        table = re.match(rb"CREATE TABLE `([^`]+)`", line).group(1)
        cols = []
        skipping_ddl = True
        continue
    if skipping_ddl:
        m = re.match(rb"\s+`([^`]+)`", line)
        if m:
            cols.append(m.group(1))
        if line.startswith(b")"):
            skipping_ddl = False
        continue
    if line.startswith(b"INSERT INTO"):
        prefix = b"INSERT INTO `%s` VALUES" % table
        assert line.startswith(prefix), line[:80]
        out.write(b"INSERT INTO `%s` (%s) VALUES" % (table, b",".join(b"`%s`" % c for c in cols)))
        line = line[len(prefix):]
        in_insert = True
    if in_insert:
        out.write(line)
        if line.rstrip().endswith(b";"):   # end of one INSERT statement
            in_insert = False
            n += 1
            if n % 20 == 0:
                out.write(b"COMMIT;\n")
        continue
    if line.startswith((b"LOCK TABLES", b"UNLOCK TABLES")):
        continue   # not needed, and LOCK TABLES would commit our transaction early
    out.write(line)

out.write(b"COMMIT;\n")
