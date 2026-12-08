#!/bin/sh
# Daily Postgres backups for the VPS stack, run by the backup service in deploy/compose.vps.yml: dumps the roles and
# data of the business and routing databases into /backups, then keeps BACKUP_KEEP_DAYS days of them.
# Restore into a fresh postgres:18 whose POSTGRES_USER matches the original: psql -f *-roles-*.sql, then pg_restore.
set -u
trap 'exit 0' TERM INT

# Dumps one database to a custom-format file, writing to a temporary name first so a failed dump never looks complete.
dump() {
  host=$1 user=$2 password=$3 db=$4 out=$5
  PGPASSWORD=$password pg_dump -h "$host" -U "$user" -d "$db" -Fc -f "$out.part" && mv "$out.part" "$out"
}

# Dumps a server's roles, so a restore recreates the logins and uf_* roles its owners, grants and policies name.
dump_roles() {
  host=$1 user=$2 password=$3 out=$4
  PGPASSWORD=$password pg_dumpall -h "$host" -U "$user" --roles-only -f "$out.part" && mv "$out.part" "$out"
}

while true; do
  stamp=$(date -u +%Y%m%dT%H%M%SZ)
  if dump_roles postgres-business "$BUSINESS_USER" "$BUSINESS_PASSWORD" "/backups/business-roles-$stamp.sql" \
    && dump_roles postgres-routing "$ROUTING_USER" "$ROUTING_PASSWORD" "/backups/routing-roles-$stamp.sql" \
    && dump postgres-business "$BUSINESS_USER" "$BUSINESS_PASSWORD" "$BUSINESS_DB" "/backups/business-$stamp.dump" \
    && dump postgres-routing "$ROUTING_USER" "$ROUTING_PASSWORD" "$ROUTING_DB" "/backups/routing-$stamp.dump"; then
    echo "backup $stamp done: $(du -sh /backups | cut -f1) kept"
  else
    echo "backup $stamp failed" >&2
  fi
  rm -f /backups/*.part
  find /backups -type f -mtime +"$BACKUP_KEEP_DAYS" -delete
  sleep 86400 &
  wait $!
done
