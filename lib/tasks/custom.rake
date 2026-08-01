#
# Kept as an alias for the provisioning tasks in lib/tasks/db_provision.rake,
# which replaced the db/*.sh scripts this task used to shell out to.
#
namespace :custom do
  desc 'Deprecated alias for db:provision:reset'
  task :db_reset do
    warn "custom:db_reset is deprecated, use 'bin/rails db:provision:reset' instead."
    Rake::Task['db:provision:reset'].invoke
  end
end
