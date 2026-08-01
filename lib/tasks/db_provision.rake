# frozen_string_literal: true
#
# Provisions the PostgreSQL objects that Rails' built-in db:* tasks cannot
# create: multiple roles, per-role resource limits, a dropped `public` schema,
# the `rideshare` schema, and ALTER DEFAULT PRIVILEGES for future objects.
#
# Replaces db/setup.sh, db/teardown.sh, db/reset.sh and db/setup_test_database.sh.
# The SQL itself still lives in db/*.sql so those files stay readable, reviewable,
# and runnable with psql on their own.
#
#   bin/rails db:provision           # roles, database, schema, grants, default privileges
#   bin/rails db:provision:test      # rideshare_test database and role
#   bin/rails db:provision:pgpass    # write connection passwords to ~/.pgpass
#   bin/rails db:provision:teardown  # drop databases and roles
#   bin/rails db:provision:reset     # teardown, provision, test, then db:migrate
#
# COMPATIBILITY: Requires PostgreSQL 16+
# ENV VARS: [DB_URL, RIDESHARE_DB_PASSWORD]
#
# These tasks deliberately do NOT depend on :environment. They run before any
# role or database exists, so they must not require a bootable Rails connection.

require 'pg'
require 'uri'
require 'fileutils'

# Runs the db/*.sql provisioning files against a PostgreSQL cluster.
#
# Each SQL file may begin with a psql `\c <database>` line. That line selects
# which database the rest of the file runs against; everything else is sent to
# the server verbatim. `:'password_to_save'` is substituted with a properly
# escaped literal, matching how psql expands a -v variable.
class RideshareDbProvisioner
  DEV_DATABASE = 'rideshare_development'
  TEST_DATABASE = 'rideshare_test'
  TEST_ROLE = 'rideshare_test'
  APP_SCHEMA = 'rideshare'

  # Order matters: roles, then the database, then objects inside it.
  SETUP_FILES = %w[
    create_role_owner.sql
    create_role_readwrite_users.sql
    create_role_readonly_users.sql
    create_role_app_user.sql
    create_role_app_readonly.sql
    create_database.sql
    revoke_drop_public_schema.sql
    create_schema.sql
    create_grants_database.sql
    create_grants_schema.sql
    alter_default_privileges_readwrite.sql
    alter_default_privileges_readonly.sql
    alter_default_privileges_public.sql
  ].freeze

  # Re-applied on their own by #apply_grants. Loading db/structure.sql drops the
  # rideshare schema, which silently takes every schema-scoped grant and default
  # privilege with it.
  GRANT_FILES = %w[
    create_grants_database.sql
    create_grants_schema.sql
    alter_default_privileges_readwrite.sql
    alter_default_privileges_readonly.sql
    alter_default_privileges_public.sql
    create_grants_existing_objects.sql
  ].freeze

  MANAGED_ROLES = %w[owner readwrite_users readonly_users app app_readonly].freeze

  class Error < StandardError; end

  def initialize(bootstrap_url:, password: nil, sql_dir: nil)
    @bootstrap_url = bootstrap_url
    @password = password
    @sql_dir = sql_dir || File.expand_path('../../db', __dir__)
    @bootstrap_database = URI.parse(bootstrap_url).path.to_s.delete_prefix('/')
    @bootstrap_database = 'postgres' if @bootstrap_database.empty?
  end

  # Roles, database, schema, grants and default privileges.
  def setup
    guard_against_existing_install!

    SETUP_FILES.each { |file| run_file(file) }

    puts "\nProvisioned #{DEV_DATABASE} (schema: #{APP_SCHEMA})."
  end

  # Re-applies the grants and default privileges without touching roles or data.
  #
  # Run this after anything that recreates the rideshare schema — notably
  # `bin/rails db:schema:load` and `db:prepare`, which replay db/structure.sql.
  def apply_grants
    GRANT_FILES.each { |file| run_file(file) }

    puts "\nRe-applied grants and default privileges on #{DEV_DATABASE}."
  end

  # The test database. Kept idempotent so it can be re-run at any time.
  def setup_test
    with_connection(@bootstrap_database) do |conn|
      unless role_exists?(conn, TEST_ROLE)
        conn.exec("CREATE ROLE #{quote_ident(TEST_ROLE)} LOGIN")
        puts "  ✔ created role #{TEST_ROLE}"
      end

      unless database_exists?(conn, TEST_DATABASE)
        # CREATE DATABASE cannot run inside a transaction block.
        conn.exec("CREATE DATABASE #{quote_ident(TEST_DATABASE)}")
        puts "  ✔ created database #{TEST_DATABASE}"
      end

      conn.exec("ALTER DATABASE #{quote_ident(TEST_DATABASE)} OWNER TO #{quote_ident(TEST_ROLE)}")

      # SUPERUSER is required to disable FK constraints while truncating tables
      # between tests. See https://stackoverflow.com/a/32213455/126688
      conn.exec("ALTER ROLE #{quote_ident(TEST_ROLE)} WITH SUPERUSER")
      conn.exec("GRANT CONNECT ON DATABASE #{quote_ident(TEST_DATABASE)} TO #{quote_ident(TEST_ROLE)}")
      conn.exec("ALTER ROLE #{quote_ident(TEST_ROLE)} SET search_path TO #{quote_ident(APP_SCHEMA)}")
    end

    with_connection(TEST_DATABASE) do |conn|
      conn.exec("CREATE SCHEMA IF NOT EXISTS #{quote_ident(APP_SCHEMA)} " \
                "AUTHORIZATION #{quote_ident(TEST_ROLE)}")
    end

    puts "\nProvisioned #{TEST_DATABASE} (schema: #{APP_SCHEMA})."
  end

  # Drops the databases and roles created by #setup. Safe to run repeatedly.
  def teardown
    with_connection(@bootstrap_database) do |conn|
      [DEV_DATABASE, TEST_DATABASE].each do |database|
        next unless database_exists?(conn, database)

        terminate_connections(conn, database)
        conn.exec("DROP DATABASE IF EXISTS #{quote_ident(database)}")
        puts "  ✔ dropped database #{database}"
      end

      # Default privileges outlive the objects they were granted on, so they
      # have to be reassigned before the role can be dropped.
      run_file('teardown_remove_default_privileges.sql') if role_exists?(conn, 'owner')

      MANAGED_ROLES.each do |role|
        next unless role_exists?(conn, role)

        conn.exec("DROP ROLE IF EXISTS #{quote_ident(role)}")
        puts "  ✔ dropped role #{role}"
      end
    end

    puts "\nTeardown complete."
  end

  # Adds the connection entries to ~/.pgpass without duplicating existing lines.
  def write_pgpass(path: File.join(Dir.home, '.pgpass'))
    entries = [
      "localhost:5432:#{DEV_DATABASE}:owner:#{@password}",
      "localhost:6432:#{DEV_DATABASE}:owner:#{@password}",
      "localhost:5432:#{DEV_DATABASE}:app:#{@password}",
      "localhost:54321:#{DEV_DATABASE}:owner:#{@password}",
      "localhost:54322:#{DEV_DATABASE}:owner:#{@password}",
      "db:5432:#{DEV_DATABASE}:owner:#{@password}",
      'db:5432:postgres:postgres:postgres',
      "*:*:*:replication_user:#{@password}",
      "*:*:*:app_readonly:#{@password}"
    ]

    existing = File.exist?(path) ? File.readlines(path, chomp: true) : []
    added = entries - existing
    return puts "~/.pgpass already up to date (#{path})" if added.empty?

    File.open(path, File::WRONLY | File::CREAT | File::APPEND, 0o600) do |file|
      file.puts('') unless existing.empty? || existing.last.to_s.empty?
      added.each { |entry| file.puts(entry) }
    end
    FileUtils.chmod(0o600, path)

    puts "Added #{added.size} entr#{added.size == 1 ? 'y' : 'ies'} to #{path} (mode 0600)"
  end

  private

  def guard_against_existing_install!
    with_connection(@bootstrap_database) do |conn|
      conflicts = MANAGED_ROLES.select { |role| role_exists?(conn, role) }
      conflicts << DEV_DATABASE if database_exists?(conn, DEV_DATABASE)
      next if conflicts.empty?

      raise Error, <<~MESSAGE
        Refusing to provision: these objects already exist:
          #{conflicts.join(', ')}

        Run 'bin/rails db:provision:reset' to drop and recreate them,
        or 'bin/rails db:provision:teardown' to remove them.
      MESSAGE
    end
  end

  # Reads a SQL file, returning the database it targets and its executable body.
  def load_sql(filename)
    path = File.join(@sql_dir, filename)
    raise Error, "Missing SQL file: #{path}" unless File.exist?(path)

    target = nil
    body = []

    File.readlines(path).each do |line|
      if (match = line.match(/\A\s*\\c(?:onnect)?\s+(\S+)/))
        target = match[1]
      elsif line.match?(/\A\s*\\/)
        # Fail loudly rather than sending a psql meta-command to the server.
        raise Error, "Unsupported psql meta-command in #{filename}: #{line.strip}"
      else
        body << line
      end
    end

    [target, body.join]
  end

  def run_file(filename)
    target, sql = load_sql(filename)
    database = target || @bootstrap_database

    with_connection(database) do |conn|
      if sql.include?("password_to_save")
        raise Error, "#{filename} needs a password but RIDESHARE_DB_PASSWORD is not set" if @password.nil?

        # Block form: the password is inserted literally, never interpreted as
        # a regexp backreference.
        sql = sql.gsub(":'password_to_save'") { conn.escape_literal(@password) }
      end

      conn.exec(sql)
    end

    puts "  ✔ #{filename}#{target ? " → #{target}" : ''}"
  rescue PG::Error => e
    raise Error, "#{filename} failed: #{e.message.strip}"
  end

  def with_connection(database)
    conn = PG.connect(connection_string(database))
    begin
      yield conn
    ensure
      conn.close
    end
  end

  def connection_string(database)
    uri = URI.parse(@bootstrap_url)
    uri.path = "/#{database}"
    uri.to_s
  end

  def role_exists?(conn, role)
    conn.exec_params('SELECT 1 FROM pg_catalog.pg_roles WHERE rolname = $1', [role]).ntuples.positive?
  end

  def database_exists?(conn, database)
    conn.exec_params('SELECT 1 FROM pg_catalog.pg_database WHERE datname = $1', [database]).ntuples.positive?
  end

  def terminate_connections(conn, database)
    conn.exec_params(<<~SQL, [database])
      SELECT pg_terminate_backend(pid)
      FROM pg_stat_activity
      WHERE datname = $1 AND pid <> pg_backend_pid()
    SQL
  end

  def quote_ident(identifier)
    PG::Connection.quote_ident(identifier)
  end
end

namespace :db do
  # Shared helpers for the provisioning tasks.
  def provisioner(require_password: true)
    db_url = ENV['DB_URL']
    if db_url.nil? || db_url.empty?
      abort <<~MESSAGE
        Error: 'DB_URL' not set, can't continue.
        This is the connection to your instance, using a superuser like 'postgres',
        connected to the 'postgres' database.

        Run: export DB_URL='postgres://postgres:@localhost:5432/postgres'
      MESSAGE
    end

    password = ENV['RIDESHARE_DB_PASSWORD']
    if require_password && (password.nil? || password.empty?)
      abort <<~MESSAGE
        Error: 'RIDESHARE_DB_PASSWORD' not set, can't continue.

        Check for an existing value in ~/.pgpass, then set it:
          export RIDESHARE_DB_PASSWORD='<your password>'

        Or generate a new one:
          export RIDESHARE_DB_PASSWORD=$(openssl rand -hex 12)
      MESSAGE
    end

    RideshareDbProvisioner.new(bootstrap_url: db_url, password: password)
  end

  desc 'Create the Rideshare roles, database, schema, grants and default privileges'
  task :provision do
    provisioner.setup
  rescue RideshareDbProvisioner::Error => e
    abort(e.message)
  end

  namespace :provision do
    desc 'Create the rideshare_test database and role'
    task :test do
      provisioner(require_password: false).setup_test
    rescue RideshareDbProvisioner::Error => e
      abort(e.message)
    end

    desc 'Re-apply grants and default privileges (needed after db:schema:load)'
    task :grants do
      provisioner(require_password: false).apply_grants
    rescue RideshareDbProvisioner::Error => e
      abort(e.message)
    end

    desc 'Drop the Rideshare databases and roles'
    task :teardown do
      provisioner(require_password: false).teardown
    rescue RideshareDbProvisioner::Error => e
      abort(e.message)
    end

    desc 'Append the Rideshare connection passwords to ~/.pgpass'
    task :pgpass do
      provisioner.write_pgpass
    rescue RideshareDbProvisioner::Error => e
      abort(e.message)
    end

    desc 'Tear down and re-provision both databases, then run migrations'
    task :reset do
      instance = provisioner
      instance.teardown
      instance.setup
      instance.setup_test
      Rake::Task['db:migrate'].invoke
    rescue RideshareDbProvisioner::Error => e
      abort(e.message)
    end
  end
end
