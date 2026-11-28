#!/bin/bash
# Daily MongoDB backup -> S3. Triggered by mongo-backup.timer (systemd), see install-mongodb.sh.
#
# Equivalent cron entry, if you prefer cron:
#   0 2 * * * root /usr/local/bin/mongo-backup.sh >> /var/log/mongo-backup.log 2>&1
#
# Config (from /etc/wiz-mongo.env): AWS_REGION, MONGO_SECRET_ID, BACKUP_BUCKET
set -euo pipefail
umask 077

if [ -z "${BACKUP_BUCKET:-}" ]; then
  # shellcheck disable=SC1091
  source /etc/wiz-mongo.env
fi
: "${AWS_REGION:?}" "${MONGO_SECRET_ID:?}" "${BACKUP_BUCKET:?}"

BACKUP_DIR=/var/backups/mongodb
TS=$(date -u +%Y%m%dT%H%M%SZ)
ARCHIVE="$BACKUP_DIR/mongodb-$TS.archive.gz"
CONF=$(mktemp /run/mongo-backup.XXXXXX.yaml)
trap 'rm -f "$CONF"' EXIT
mkdir -p "$BACKUP_DIR"

# The backup user's password is fetched at run time (nothing stored on disk long-term)
# and handed to mongodump via a 0600 config file instead of argv.
SECRET_JSON=$(aws secretsmanager get-secret-value --region "$AWS_REGION" \
  --secret-id "$MONGO_SECRET_ID" --query SecretString --output text)
BACKUP_USER=$(printf '%s' "$SECRET_JSON" | python3 -c 'import json,sys; print(json.load(sys.stdin)["backup_username"])')
printf '%s' "$SECRET_JSON" | python3 -c 'import json,sys; print("password: \"%s\"" % json.load(sys.stdin)["backup_password"])' > "$CONF"
unset SECRET_JSON

echo "dumping MongoDB to $ARCHIVE"
mongodump --host 127.0.0.1 --port 27017 \
  --username "$BACKUP_USER" --authenticationDatabase admin --config "$CONF" \
  --archive="$ARCHIVE" --gzip

KEY="backups/$(basename "$ARCHIVE")"
aws s3 cp "$ARCHIVE" "s3://$BACKUP_BUCKET/$KEY" --region "$AWS_REGION" --only-show-errors
echo "uploaded s3://$BACKUP_BUCKET/$KEY ($(stat -c %s "$ARCHIVE") bytes)"

# Keep 3 days locally; S3 lifecycle handles long-term retention.
find "$BACKUP_DIR" -name 'mongodb-*.archive.gz' -mtime +3 -delete
