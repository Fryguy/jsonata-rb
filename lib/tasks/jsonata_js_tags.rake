# frozen_string_literal: true

# The jsonata-js tags workflow (.github/workflows/jsonata-js-tags.yaml); the steps are in jsonata_js_tags.rb.
namespace :jsonata_js do
  desc 'Tag the commits that sync a jsonata-js release tag, and open an issue for each (DRY_RUN=1: local only)'
  task :tags do
    require_relative 'jsonata_js_tags'
    JsonataJs.tag
  end
end
