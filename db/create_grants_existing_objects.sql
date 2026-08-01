-- Grants for objects that ALREADY exist in the rideshare schema.
--
-- ALTER DEFAULT PRIVILEGES only affects objects created *after* it runs. Loading
-- db/structure.sql drops and recreates the rideshare schema (the dump is taken
-- with --clean), which destroys the schema-scoped default privileges along with
-- it, because pg_default_acl references the schema by OID. Tables created during
-- that load therefore end up with no grants at all.
--
-- Re-applying these statements grants on what is already there. Pair it with the
-- alter_default_privileges_*.sql files, which cover everything created later.
\c rideshare_development

GRANT SELECT, INSERT, UPDATE, DELETE ON ALL TABLES IN SCHEMA rideshare TO readwrite_users;
GRANT USAGE, SELECT, UPDATE ON ALL SEQUENCES IN SCHEMA rideshare TO readwrite_users;
GRANT EXECUTE ON ALL FUNCTIONS IN SCHEMA rideshare TO readwrite_users;

GRANT SELECT ON ALL TABLES IN SCHEMA rideshare TO readonly_users;
GRANT USAGE, SELECT ON ALL SEQUENCES IN SCHEMA rideshare TO readonly_users;
GRANT EXECUTE ON ALL FUNCTIONS IN SCHEMA rideshare TO readonly_users;
