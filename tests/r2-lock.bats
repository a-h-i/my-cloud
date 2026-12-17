#!/usr/bin/env bats
# What a stolen server token can do to the locked test bucket on R2. Needs the TEST_S3_* variables.

load backup-helpers

setup_file() {
  : "${TEST_S3_ENDPOINT:?run with sops exec-env secrets/admin.sops.env}"
  lose_a_server
}

teardown_file() { clean_up; }

@test "the server token cannot delete or overwrite a backup" {
  run s3_python "
from botocore.exceptions import ClientError
objects = client.list_objects_v2(Bucket=bucket, Prefix='$RUN-first/')['Contents']
for o in objects:
    for call, extra in ((client.delete_object, {}), (client.put_object, {'Body': b'garbage'})):
        try:
            call(Bucket=bucket, Key=o['Key'], **extra)
            print('ALLOWED', call.__name__, o['Key'])
        except ClientError as e:
            assert e.response['Error']['Code'] == 'ObjectLockedByBucketPolicy', e
after = client.list_objects_v2(Bucket=bucket, Prefix='$RUN-first/')['Contents']
print(len(objects) > 3, [o['ETag'] for o in objects] == [o['ETag'] for o in after])"
  [ "$output" = "True True" ]
}

@test "the server token cannot change the expiry rules" {
  run s3_python "
from botocore.exceptions import ClientError
rule = {'ID': 'x', 'Status': 'Enabled', 'Filter': {'Prefix': 'no-such-prefix/'}, 'Expiration': {'Days': 1}}
try:
    client.put_bucket_lifecycle_configuration(Bucket=bucket, LifecycleConfiguration={'Rules': [rule]})
    print('ALLOWED')
except ClientError as e:
    print(e.response['Error']['Code'])"
  [ "$output" = "AccessDenied" ]
}

@test "archiving a log file twice succeeds, and a different file under its name fails" {
  # shellcheck disable=SC2016
  run in_image twice "$RUN-twice" --rm -u postgres -- bash -c '
    cd "$(mktemp -d)"
    wal="$PWD/000000010000000000000001"
    echo first >"$wal"
    archive-wal "$wal" && archive-wal "$wal" || exit 99
    echo second >"$wal"
    archive-wal "$wal"
  '
  [ "$status" -ne 0 ]
  [ "$status" -ne 99 ]
  [[ "$output" == *"is already archived"* ]]
}

@test "a false newer backup is avoided by restoring to an earlier time" {
  s3_python "
import datetime, re
base = '$RUN-first/base/'
real = client.list_objects_v2(Bucket=bucket, Prefix=base)['Contents'][0]['Key'].split('/')[2]
info = client.get_object(Bucket=bucket, Key=f'{base}{real}/backup.info')['Body'].read().decode()
now = datetime.datetime.now(datetime.timezone.utc)
info = re.sub('(?m)^(begin_time|end_time)=.*', lambda m: f'{m[1]}={now.isoformat(sep=\" \")}', info)
false = base + now.strftime('%Y%m%dT%H%M%S')
client.put_object(Bucket=bucket, Key=f'{false}/backup.info', Body=info.encode())
client.put_object(Bucket=bucket, Key=f'{false}/data.tar.zst', Body=b'garbage')"
  run restore fooled
  [ "$status" -ne 0 ]
  restore careful "$BETWEEN"
  start_postgres careful "$RUN-careful"
  [ "$(sql careful 'select v from t order by v')" = before ]
}
