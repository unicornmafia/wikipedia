#!/bin/bash
# Load the enwiki dumps into the MediaWiki database of the `wiki` stack.
# Each step leaves a marker in $STAGE/.done-<step>; re-running skips finished steps.
#
#   load.sh all            # every step below, in order
#   load.sh <step> ...     # schema prepare convert load_tsv load_sql reconcile indexes finish
#
# Env: DUMP (date, default 20261201), STAGE (TSV dir), DUMPS (dump dir), LIMIT_STREAMS (test runs)
set -euo pipefail
DUMP=${DUMP:-20261201}
DUMPS=${DUMPS:-/mnt/nas/mediawiki/dumps/$DUMP}
STAGE=${STAGE:-/mnt/nas/mediawiki/stage}          # must be what the db service mounts at /stage
HDD_DIR=/mnt/nas/mediawiki/db-hdd                  # path as seen inside the db container
HERE=$(cd "$(dirname "$0")" && pwd)

# Bulky, rarely-random-read tables go on the NAS drive; everything else stays on the SSD.
HDD_TABLES="text pagelinks templatelinks externallinks objectcache"
COMPRESSED_TABLES="pagelinks templatelinks externallinks categorylinks linktarget redirect page_props langlinks iwlinks imagelinks"
TSV_TABLES="page revision slots content text comment actor content_models"
SQL_TABLES="linktarget redirect categorylinks category page_props page_restrictions langlinks iwlinks imagelinks"
# Huge all-integer link tables on the NAS drive. Their dumps are NOT in primary-key order, and
# random inserts into a 50G+ table on a hard drive crawl (~400 IOPS: pagelinks was 50% done
# after 25 h). So: dump -> TSV -> sort by primary key -> LOAD DATA (pure appends).
SORTED_TABLES="pagelinks templatelinks"
# externallinks is skipped: 4.4G dump with the same problem, only used by Special:LinkSearch.
LOAD_TABLES="$TSV_TABLES $SQL_TABLES $SORTED_TABLES"

log() { echo "$(date '+%F %T') $*"; }
db_ctr() { docker ps -qf label=com.docker.swarm.service.name=wiki_db | head -1; }
mw_ctr() { docker ps -qf label=com.docker.swarm.service.name=wiki_mediawiki | head -1; }
sql() { docker exec -i "$(db_ctr)" sh -c 'exec mariadb -uroot -p"$(cat /run/secrets/wiki_db_root_password)" --batch --skip-column-names wiki'; }
q() { echo "$1" | sql; }
mw() { docker exec -i "$(mw_ctr)" php maintenance/run.php "$@"; }
done_mark() { touch "$STAGE/.done-$1"; }
is_done() { [ -e "$STAGE/.done-$1" ]; }

step_schema() {
  if [ "$(q "SHOW TABLES LIKE 'page'")" = page ]; then log "schema exists"; return; fi
  log "creating MediaWiki tables"
  mw installPreConfigured
}

step_prepare() {
  log "emptying content tables (drops the installer's Main Page)"
  for t in $LOAD_TABLES slot_roles recentchanges page page_props; do q "TRUNCATE TABLE \`$t\`"; done
  q "INSERT INTO slot_roles (role_id, role_name) VALUES (1, 'main')"

  for t in $HDD_TABLES; do
    log "moving $t to the NAS drive"
    ddl=$(q "SHOW CREATE TABLE \`$t\`" | cut -f2- | sed 's/\\n/\n/g')
    q "DROP TABLE \`$t\`"
    q "$ddl DATA DIRECTORY='$HDD_DIR'"
  done
  for t in $COMPRESSED_TABLES; do
    log "compressing $t"; q "ALTER TABLE \`$t\` ROW_FORMAT=COMPRESSED KEY_BLOCK_SIZE=8"
  done

  # Secondary indexes make bulk loads slow (random writes). Save them, drop them, re-add later.
  for t in $LOAD_TABLES; do
    f="$STAGE/indexes-$t.sql"
    [ -e "$f" ] && continue
    adds=$(q "SHOW CREATE TABLE \`$t\`" | cut -f2- | sed 's/\\n/\n/g' \
           | { grep -E '^\s+(UNIQUE )?KEY ' || true; } | sed -E 's/^\s+/ADD /; s/,$//' | paste -sd, -)
    if [ -n "$adds" ]; then
      echo "ALTER TABLE \`$t\` $adds;" > "$f"
      drops=$(q "SHOW CREATE TABLE \`$t\`" | cut -f2- | sed 's/\\n/\n/g' \
              | { grep -E '^\s+(UNIQUE )?KEY ' || true; } | sed -E 's/^\s+(UNIQUE )?KEY (`[^`]+`).*/DROP KEY \2/' | paste -sd, -)
      q "ALTER TABLE \`$t\` $drops"
    else
      : > "$f"
    fi
    log "dropped secondary indexes on $t"
  done
}

step_convert() {
  log "converting XML to TSV (about an hour)"
  python3 "$HERE/xml2tsv.py" "$DUMPS/enwiki-$DUMP-pages-articles-multistream.xml.bz2" \
    "$DUMPS/enwiki-$DUMP-pages-articles-multistream-index.txt.bz2" "$STAGE" \
    ${LIMIT_STREAMS:+--limit-streams $LIMIT_STREAMS}
}

step_load_tsv() {
  for t in $TSV_TABLES; do
    is_done "tsv-$t" && continue
    log "LOAD DATA $t ($(du -h "$STAGE/$t.tsv" | cut -f1))"
    q "TRUNCATE TABLE \`$t\`"
    printf "SET unique_checks=0; SET foreign_key_checks=0;\nLOAD DATA INFILE '/stage/%s.tsv' INTO TABLE \`%s\`;\n" "$t" "$t" | sql
    done_mark "tsv-$t"
  done
}

step_load_sql() {
  for t in $SQL_TABLES; do
    is_done "sql-$t" && continue
    f="$DUMPS/enwiki-$DUMP-$t.sql.gz"
    log "loading $t ($(du -h "$f" | cut -f1) compressed)"
    q "TRUNCATE TABLE \`$t\`"
    zcat "$f" | python3 "$HERE/sqlfilter.py" | sql
    done_mark "sql-$t"
  done
  for t in $SORTED_TABLES; do
    is_done "sql-$t" && continue
    f="$DUMPS/enwiki-$DUMP-$t.sql.gz"
    # Dump columns are (from, from_namespace, target_id); primary key is (from, target_id).
    p=${t:0:1}l   # pl / tl
    # If a separate job is already building this TSV, wait for it rather than race it.
    while [ ! -e "$STAGE/$t.tsv" ] && pgrep -f "mk-sorted.sh|$t.tsv.tmp" >/dev/null; do sleep 60; done
    if [ ! -e "$STAGE/$t.tsv" ]; then
      log "$t: dump -> sorted TSV ($(du -h "$f" | cut -f1) compressed)"
      zcat "$f" \
        | LC_ALL=C sed -n 's/^(\([0-9]*\),\([0-9-]*\),\([0-9]*\))[,;]$/\1\t\2\t\3/p' \
        | LC_ALL=C sort -t "$(printf '\t')" -k1,1n -k3,3n -S 4G --parallel=3 \
            -T /mnt/nas/mediawiki/db-tmp -o "$STAGE/$t.tsv.tmp"
      mv "$STAGE/$t.tsv.tmp" "$STAGE/$t.tsv"
    fi
    log "$t: LOAD DATA $(du -h "$STAGE/$t.tsv" | cut -f1)"
    q "TRUNCATE TABLE \`$t\`"
    printf "SET unique_checks=0; SET foreign_key_checks=0;\nLOAD DATA INFILE '/stage/%s.tsv' INTO TABLE \`%s\` (%s_from, %s_from_namespace, %s_target_id);\n" \
      "$t" "$t" "$p" "$p" "$p" | sql
    done_mark "sql-$t"
  done
}

step_reconcile() {
  # The XML dump takes days to write, so pages moved or deleted meanwhile show up under stale
  # titles (two page ids with one title breaks page_name_title). page.sql is a later, consistent
  # snapshot that matches the link tables: take titles from it, drop pages it no longer has.
  log "page.sql -> pagesql.tsv"
  zcat "$DUMPS/enwiki-$DUMP-page.sql.gz" \
    | perl -ne "print \"\$1\t\$2\t\$3\n\" if /^\((\d+),(-?\d+),'((?:[^'\\\\]|\\\\.)*)'/" \
    > "$STAGE/pagesql.tsv"
  sql <<'EOF'
DROP TABLE IF EXISTS pagesql;
CREATE TABLE pagesql (ps_id INT UNSIGNED NOT NULL PRIMARY KEY, ps_ns INT NOT NULL, ps_title VARBINARY(255) NOT NULL);
LOAD DATA INFILE '/stage/pagesql.tsv' INTO TABLE pagesql;
CREATE TEMPORARY TABLE gone AS SELECT page_id, page_latest FROM page LEFT JOIN pagesql ON ps_id=page_id WHERE ps_id IS NULL;
SELECT CONCAT('deleting ', COUNT(*), ' pages gone from page.sql') FROM gone;
DELETE s FROM slots s JOIN gone g ON s.slot_revision_id=g.page_latest;
DELETE r FROM revision r JOIN gone g ON r.rev_id=g.page_latest;
DELETE p FROM page p JOIN gone g ON p.page_id=g.page_id;
UPDATE page JOIN pagesql ON ps_id=page_id SET page_namespace=ps_ns, page_title=ps_title
  WHERE ps_ns<>page_namespace OR ps_title<>page_title;
SELECT CONCAT('retitled ', ROW_COUNT(), ' pages');
COMMIT;
DROP TABLE pagesql;
EOF
}

step_indexes() {
  for t in $LOAD_TABLES; do
    is_done "idx-$t" && continue
    f="$STAGE/indexes-$t.sql"
    if [ -s "$f" ]; then log "building indexes on $t"; sql < "$f"; fi
    done_mark "idx-$t"
  done
}

step_finish() {
  log "interwiki map"; sql < "$HERE/interwiki.sql"
  # initSiteStats counts articles by joining page with pagelinks (1.7B rows); it runs past
  # Swarm's ~15 min idle-connection cutoff and dies. Use the dump's article count instead
  # (it is sharded over 10 rows that add up) and our own page/edit counts.
  log "site statistics"
  good=$(zcat "$DUMPS/enwiki-$DUMP-site_stats.sql.gz" | sed -n 's/^([0-9]*,[0-9]*,\([0-9]*\),.*/\1/p' | paste -sd+ | bc)
  q "DELETE FROM site_stats; INSERT INTO site_stats (ss_row_id, ss_total_edits, ss_good_articles, ss_total_pages, ss_users, ss_active_users, ss_images)
     SELECT 1, COUNT(*), $good, COUNT(*), (SELECT COUNT(*) FROM user), 0, 0 FROM page; COMMIT;"
  log "update.php (should find nothing to do)"; mw update --quick
  log "row counts:"
  for t in page revision text categorylinks pagelinks linktarget; do
    echo "  $t: $(q "SELECT TABLE_ROWS FROM information_schema.TABLES WHERE TABLE_SCHEMA='wiki' AND TABLE_NAME='$t'")"
  done
}

steps=("$@"); [ "${1:-}" = all ] && steps=(schema prepare convert load_tsv load_sql reconcile indexes finish)
[ ${#steps[@]} -gt 0 ] || { sed -n '2,9p' "$0"; exit 1; }
mkdir -p "$STAGE"
for i in $(seq 60); do q "SELECT 1" >/dev/null 2>&1 && break; log "waiting for the database"; sleep 10; done
for s in "${steps[@]}"; do
  if is_done "$s"; then log "== $s already done"; continue; fi
  log "== $s"; "step_$s"; done_mark "$s"
done
log "finished: ${steps[*]}"
