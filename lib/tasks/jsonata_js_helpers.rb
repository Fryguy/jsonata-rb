# frozen_string_literal: true

# Helpers shared by the jsonata-js sync tasks (jsonata_js_sync.rb) and the jsonata-js tags task
# (jsonata_js_tags.rb).
#
# Results are printed, and written as step outputs to $GITHUB_OUTPUT when it is set. DRY_RUN=1 makes the tasks work
# locally without pushing.
#
# This only uses the Ruby standard library, and is only loaded when one of those tasks runs.

require 'fileutils'
require 'json'
require 'open3'

# Write output immediately, so that it stays in order with the output of the commands run (e.g. within log groups)
$stdout.sync = true

module JsonataJs
  REPO = 'jsonata-js/jsonata'
  DIR = 'vendor/jsonata-js'
  VERSION_FILE = 'lib/jsonata/version.rb'
  CODEOWNERS_FILE = '.github/CODEOWNERS'
  SHORT_SHA = 8 # the length of abbreviated commit SHAs in commit messages and the PR
  # The model that ports the changes, and the attribution for its commits and PRs; update them together
  CLAUDE_MODEL = 'claude-opus-5-5'
  CO_AUTHOR = 'Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>'
  GENERATED_WITH = "\u{1F916} Generated with [Claude Code](https://claude.com/claude-code) using Claude Opus 5.5"
  BOT_NAME = 'github-actions[bot]'
  BOT_EMAIL = '41898282+github-actions[bot]@users.noreply.github.com'

  module_function

  def short(commit)
    commit[0, SHORT_SHA]
  end

  # The owners of all files (the * pattern) in CODEOWNERS, to ping in the PR
  def codeowners
    return [] unless File.exist?(CODEOWNERS_FILE)

    File.readlines(CODEOWNERS_FILE).map { |l| l.sub(/#.*/, '').split }.select { |pattern, *| pattern == '*' }.flat_map { |_, *o| o }.uniq
  end

  # The jsonata-js commit recorded in this repo's HEAD
  def recorded_commit
    capture('git', 'ls-tree', 'HEAD', DIR).split[2]
  end

  def version_at(commit)
    capture('git', 'show', "#{commit}:#{VERSION_FILE}")[/VERSION = '([^']*)'/, 1]
  end

  # The checkout does not keep the token in .git/config (so Claude cannot push), so fetch and push through a URL
  # with the token. Locally, use origin.
  def remote_url
    token, repo = ENV.values_at('GH_TOKEN', 'GITHUB_REPOSITORY')
    token && repo ? "https://x-access-token:#{token}@github.com/#{repo}.git" : 'origin'
  end

  def configure_git
    run('git', 'config', 'user.name', BOT_NAME)
    run('git', 'config', 'user.email', BOT_EMAIL)
  end

  def run_url
    server, repo, id = ENV.values_at('GITHUB_SERVER_URL', 'GITHUB_REPOSITORY', 'GITHUB_RUN_ID')
    repo ? "#{server}/#{repo}/actions/runs/#{id}" : 'local run'
  end

  def output(name, value)
    puts "#{name}=#{value}"
    File.write(ENV['GITHUB_OUTPUT'], "#{name}=#{value}\n", :mode => 'a') if ENV['GITHUB_OUTPUT']
    value
  end

  # Commands are not echoed, and failures do not print them in full, as fetch and push URLs contain the token
  def capture(*cmd)
    out, status = Open3.capture2(*cmd)
    abort("#{cmd.first} #{cmd[1]} failed") unless status.success?
    out
  end

  def run(*cmd, stdin: nil)
    if stdin
      out, status = Open3.capture2(*cmd, :stdin_data => stdin)
      print(out)
      ok = status.success?
    else
      ok = system(*cmd)
    end
    abort("#{cmd.first} #{cmd[1]} failed") unless ok
  end
end
