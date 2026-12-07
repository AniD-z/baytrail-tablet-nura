#!/bin/sh
# Recovery-stick hook: force full e2fsck repair of the root fs BEFORE the
# init's own e2fsck -p runs, so a damaged root never blocks boot with the
# "needs manual repair" prompt. Output goes to the console on purpose.
DEV=$(blkid --label pmOS_root 2>/dev/null)
[ -z "$DEV" ] && exit 0
i=0
while [ "$i" -lt 15 ] && [ ! -b "$DEV" ]; do
    sleep 1
    i=$((i + 1))
done
[ -b "$DEV" ] || exit 0
echo "twg10: checking $DEV ..."
e2fsck -f -y "$DEV"
echo "twg10: fsck done (rc=$?), continuing boot."
