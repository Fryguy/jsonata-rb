# frozen_string_literal: true

require 'bundler/gem_tasks'
require 'rake'
require 'rspec/core/rake_task'

# Load the tasks in lib/tasks/*.rake
Rake.add_rakelib('lib/tasks')

RSpec::Core::RakeTask.new(:spec)

task :default => :spec

desc 'Run RSpec tests'
task :test => :spec
