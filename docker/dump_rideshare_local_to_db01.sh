# Provision an empty rideshare_development database on the db01 instance.
#
# The provisioning task connects over the network, so it runs locally against
# db01's mapped port (54321) instead of being copied into the container. The
# db01 image has no Ruby, which is why this used to shell out to db/setup.sh.
#
# Preconditions:
# - env var RIDESHARE_DB_PASSWORD is set
#
DB_URL="postgres://postgres:postgres@localhost:54321/postgres" \
  bin/rails db:provision

# Once created, we won't migrate there, since we'll be copying
# tables using pg_dump

# Connect to db01 and confirm:
# - schema "rideshare" exists (\dn)
# - database "rideshare_development" exists
# - database is empty (has no tables)
docker exec --user postgres -it db01 \
  psql -d rideshare_development

# Dump the local rideshare_development database into a file
pg_dump -U postgres \
  -h localhost rideshare_development > rideshare_dump.sql

# Check the size
du -h rideshare_dump.sql

# Restore rideshare_development from the file
# to db01
# Warning: this might take a few moments!
PGPASSWORD=postgres psql -U postgres \
  -h localhost \
  -p 54321 \
  -d rideshare_development < rideshare_dump.sql

# Connect again and confirm the tables and row data
# have been loaded
# NOTE: connect as "owner"
#
docker exec --user postgres -it db01 \
  psql -U owner -d rideshare_development

# SELECT COUNT(*) FROM users; -- 20210
