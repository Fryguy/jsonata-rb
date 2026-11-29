# frozen_string_literal: true

# The jsonata-js sync workflow (.github/workflows/jsonata-js-sync.yaml); the steps are in jsonata_js_sync.rb.
namespace :jsonata_js do
  namespace :sync do
    desc 'Check whether there is a new jsonata-js commit, or a master commit, that the sync PR lacks'
    task :check do
      require_relative 'jsonata_js_sync'
      JsonataJs.check
    end
  end

  desc 'Port each new jsonata-js commit as its own commit, then push and open the sync PR (DRY_RUN=1: local only)'
  task :sync do
    require_relative 'jsonata_js_sync'
    JsonataJs.sync
  end
end
