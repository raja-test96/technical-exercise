#!/bin/bash
# Bootstraps the MongoDB VM (runs once from EC2 user-data as root).
#
#  - Installs an intentionally OUTDATED MongoDB (4.4.x, EOL Feb 2024) on Ubuntu 20.04.
#  - Enables authentication and creates three users (admin / app / backup).
#    Passwords are read from AWS Secrets Manager at boot, so they never appear in user-data.
#  - Listens on all interfaces; network access is restricted by the security group
#    to the EKS cluster security group only.
#  - Installs the daily backup job (systemd timer -> mongo-backup.sh -> S3).
#
# Config comes from /etc/wiz-mongo.env (written by user-data):
#   AWS_REGION, MONGO_SECRET_ID, BACKUP_BUCKET, MONGODB_VERSION, BACKUP_SCHEDULE
set -euo pipefail
# 022, not 027: apt verifies repo signatures as the unprivileged `_apt` user, which must be
# able to read the keyring. Sensitive files get explicit modes below (mktemp 600, dirs 700).
umask 022

LOG=/var/log/mongo-bootstrap.log
exec > >(tee -a "$LOG") 2>&1
echo "=== mongo bootstrap started $(date -u +%FT%TZ)"

# shellcheck disable=SC1091
source /etc/wiz-mongo.env
: "${AWS_REGION:?}" "${MONGO_SECRET_ID:?}" "${BACKUP_BUCKET:?}" "${MONGODB_VERSION:?}" "${BACKUP_SCHEDULE:?}"

DONE_MARKER=/var/lib/mongo-bootstrap.done
if [ -f "$DONE_MARKER" ]; then
  echo "already bootstrapped, nothing to do"
  exit 0
fi

export DEBIAN_FRONTEND=noninteractive
# On first boot cloud-init/unattended-upgrades hold the dpkg lock; wait for it instead of failing.
apt_get() { apt-get -o DPkg::Lock::Timeout=900 "$@"; }

# ---------------------------------------------------------------- packages
apt_get update -y
apt_get install -y --no-install-recommends gnupg curl unzip python3 ca-certificates

if ! command -v aws >/dev/null 2>&1; then
  curl -fsSL "https://awscli.amazonaws.com/awscli-exe-linux-x86_64.zip" -o /tmp/awscliv2.zip
  unzip -q -o /tmp/awscliv2.zip -d /tmp
  /tmp/aws/install --update
  rm -rf /tmp/aws /tmp/awscliv2.zip
fi

MAJOR_MINOR=$(echo "$MONGODB_VERSION" | cut -d. -f1,2)
curl -fsSL "https://www.mongodb.org/static/pgp/server-${MAJOR_MINOR}.asc" \
  | gpg --dearmor --yes -o "/usr/share/keyrings/mongodb-server-${MAJOR_MINOR}.gpg"
echo "deb [ arch=amd64 signed-by=/usr/share/keyrings/mongodb-server-${MAJOR_MINOR}.gpg ] https://repo.mongodb.org/apt/ubuntu focal/mongodb-org/${MAJOR_MINOR} multiverse" \
  > "/etc/apt/sources.list.d/mongodb-org-${MAJOR_MINOR}.list"
apt_get update -y

PKGS="mongodb-org mongodb-org-server mongodb-org-shell mongodb-org-mongos mongodb-org-tools mongodb-org-database-tools-extra"
PINNED=""
for p in $PKGS; do PINNED="$PINNED $p=$MONGODB_VERSION"; done
# shellcheck disable=SC2086
apt_get install -y $PINNED
# INTENTIONAL: hold the outdated version so unattended-upgrades never patches it.
# shellcheck disable=SC2086
apt-mark hold $PKGS

# ---------------------------------------------------------------- secrets
# Read once, parse from stdin (never via argv, which is visible in `ps`).
SECRET_JSON=$(aws secretsmanager get-secret-value --region "$AWS_REGION" \
  --secret-id "$MONGO_SECRET_ID" --query SecretString --output text)
secret_field() { printf '%s' "$SECRET_JSON" | python3 -c 'import json,sys; print(json.load(sys.stdin)[sys.argv[1]])' "$1"; }
ADMIN_USER=$(secret_field admin_username)
ADMIN_PW=$(secret_field admin_password)
APP_USER=$(secret_field app_username)
APP_PW=$(secret_field app_password)
APP_DB=$(secret_field app_database)
BACKUP_USER=$(secret_field backup_username)
BACKUP_PW=$(secret_field backup_password)
unset SECRET_JSON

# ---------------------------------------------------------------- mongod config
cat > /etc/mongod.conf <<'EOF'
storage:
  dbPath: /var/lib/mongodb
  journal:
    enabled: true
systemLog:
  destination: file
  logAppend: true
  path: /var/log/mongodb/mongod.log
net:
  port: 27017
  # Listen on all interfaces. Reachability is enforced by the AWS security group,
  # which only allows 27017 from the EKS cluster security group.
  bindIp: 0.0.0.0
security:
  authorization: enabled
processManagement:
  timeZoneInfo: /usr/share/zoneinfo
EOF

systemctl enable mongod
systemctl restart mongod

for _ in $(seq 1 60); do
  if mongo --quiet --eval 'db.runCommand({ping: 1}).ok' 2>/dev/null | grep -q 1; then break; fi
  sleep 2
done

# ---------------------------------------------------------------- users
# Uses the localhost exception to create the first (root) user, then authenticates.
# The script is written to a root-only temp file so passwords never hit the process list.
INIT_JS=$(mktemp /root/mongo-init.XXXXXX.js)
chmod 600 "$INIT_JS"
cat > "$INIT_JS" <<EOF
// Passwords are alphanumeric (Terraform random_password special=false), so quoting is safe.
var admin = db.getSiblingDB('admin');
try { admin.createUser({user: '${ADMIN_USER}', pwd: '${ADMIN_PW}', roles: [{role: 'root', db: 'admin'}]}); }
catch (e) { print('admin user: ' + e.message); }
admin.auth('${ADMIN_USER}', '${ADMIN_PW}');
try { admin.createUser({user: '${APP_USER}', pwd: '${APP_PW}', roles: [{role: 'readWrite', db: '${APP_DB}'}]}); }
catch (e) { print('app user: ' + e.message); }
try { admin.createUser({user: '${BACKUP_USER}', pwd: '${BACKUP_PW}', roles: [{role: 'backup', db: 'admin'}]}); }
catch (e) { print('backup user: ' + e.message); }
print('users: ' + JSON.stringify(admin.system.users.find({}, {user: 1, _id: 0}).toArray()));
EOF
mongo --quiet admin "$INIT_JS"
shred -u "$INIT_JS" 2>/dev/null || rm -f "$INIT_JS"
unset ADMIN_PW APP_PW BACKUP_PW

# ---------------------------------------------------------------- daily backups
# mongo-backup.sh is written to /usr/local/bin by user-data.
mkdir -p /var/backups/mongodb
chmod 700 /var/backups/mongodb

cat > /etc/systemd/system/mongo-backup.service <<'EOF'
[Unit]
Description=Dump MongoDB and upload the archive to S3
Wants=network-online.target
After=network-online.target mongod.service

[Service]
Type=oneshot
EnvironmentFile=/etc/wiz-mongo.env
ExecStart=/usr/local/bin/mongo-backup.sh
EOF

cat > /etc/systemd/system/mongo-backup.timer <<EOF
[Unit]
Description=Daily MongoDB backup to S3

[Timer]
OnCalendar=${BACKUP_SCHEDULE}
Persistent=true
RandomizedDelaySec=300

[Install]
WantedBy=timers.target
EOF

systemctl daemon-reload
systemctl enable --now mongo-backup.timer

# First backup immediately, so the bucket has content to verify right after deploy.
systemctl start mongo-backup.service || echo "WARN: initial backup failed, see journalctl -u mongo-backup"

touch "$DONE_MARKER"
echo "=== mongo bootstrap finished $(date -u +%FT%TZ): $(mongod --version | head -1)"
