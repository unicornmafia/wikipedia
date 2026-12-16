#!/bin/bash
# Deploy the wiki stack and run the whole import in the background.
# Run after setup-ssd.sh. Progress: /mnt/nas/mediawiki/load.log
set -euo pipefail
cd "$(dirname "$0")"
mountpoint -q /srv/wikidb || { echo "/srv/wikidb is not mounted; run: sudo bash setup-ssd.sh"; exit 1; }
tail -1 /mnt/nas/mediawiki/dumps/download.log | grep -q "ALL OK" || { echo "dumps not downloaded/verified yet; see /mnt/nas/mediawiki/dumps/download.log"; exit 1; }
docker stack deploy --detach=true -c wiki.yml wiki
nohup bash import/load.sh all > /mnt/nas/mediawiki/load.log 2>&1 &
echo "import started (pid $!); follow with: tail -f /mnt/nas/mediawiki/load.log"
