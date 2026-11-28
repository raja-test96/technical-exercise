# Offline test harness for the MongoDB VM bootstrap + backup scripts.
# Runs the REAL scripts on Ubuntu 20.04 (same OS as the VM) with `aws` and `systemctl`
# replaced by local stubs, then asserts auth is enforced and a backup archive "uploaded".
#
#   docker build -f database/test/Dockerfile database/
FROM ubuntu:20.04

ENV DEBIAN_FRONTEND=noninteractive
COPY test/stubs/ /usr/local/sbin/
COPY installation/install-mongodb.sh /usr/local/sbin/mongo-bootstrap.sh
COPY backup/mongo-backup.sh /usr/local/bin/mongo-backup.sh
RUN chmod 0755 /usr/local/sbin/* /usr/local/bin/mongo-backup.sh \
 && printf '%s\n' AWS_REGION=us-east-1 MONGO_SECRET_ID=test/mongodb BACKUP_BUCKET=test-bucket \
      MONGODB_VERSION=4.4.29 "BACKUP_SCHEDULE='*-*-* 02:00:00 UTC'" > /etc/wiz-mongo.env

# 1) bootstrap: installs Mongo 4.4, enables auth, creates users, installs timer, runs first backup
RUN /usr/local/sbin/mongo-bootstrap.sh \
 && echo "--- version check" && mongod --version | head -1 \
 && echo "--- unauthenticated read must FAIL" \
 && ! mongo --quiet --eval 'db.getSiblingDB("go-mongodb").user.countDocuments({})' \
 && echo "--- app user can write go-mongodb" \
 && mongo --quiet -u tasky -p apppw --authenticationDatabase admin go-mongodb --eval 'db.todos.insertOne({name:"bootstrap-test"}).acknowledged' | grep -q true \
 && echo "--- app user cannot read admin db" \
 && ! mongo --quiet -u tasky -p apppw --authenticationDatabase admin admin --eval 'db.system.users.find().toArray()' \
 && echo "--- run backup again (as the timer would)" \
 && sleep 1 \
 && /usr/local/bin/mongo-backup.sh \
 && ls -l /tmp/fake-s3/test-bucket/backups/ \
 && test "$(ls /tmp/fake-s3/test-bucket/backups/ | wc -l)" -ge 2 \
 && echo "--- archive restores and contains the test doc" \
 && mongorestore --quiet -u admin -p adminpw --authenticationDatabase admin --gzip \
      --archive="$(ls -1 /tmp/fake-s3/test-bucket/backups/* | tail -1)" --nsFrom 'go-mongodb.*' --nsTo 'restored.*' \
 && mongo --quiet -u admin -p adminpw --authenticationDatabase admin restored --eval 'db.todos.countDocuments({name:"bootstrap-test"})' | grep -q 1 \
 && echo "--- passwords not left on disk" \
 && ! grep -rl -e apppw -e backuppw -e adminpw /root /run /tmp /var/backups 2>/dev/null | grep -v fake-s3 \
 && mongod --shutdown --dbpath /var/lib/mongodb \
 && echo "ALL MONGO BOOTSTRAP TESTS PASSED"
