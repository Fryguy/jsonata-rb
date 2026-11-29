# frozen_string_literal: true

# The steps of the jsonata-js tags workflow (.github/workflows/jsonata-js-tags.yaml), run by the jsonata_js:tags task
# (jsonata_js_tags.rake).
#
#   rake jsonata_js:tags  # tag the commits that sync a jsonata-js release tag, and open an issue for each
#
# It relies on the sync PR being merged with "Rebase and merge" (see jsonata_js_sync.rb), so that every jsonata-js
# commit keeps a matching commit on master; it finds commits by their submodule commit, so the new SHAs do not
# matter.
#
# `tag` opens an issue for each tag it pushes, pinging the code owners, as nothing else is triggered by the tag
# (tags pushed with the workflow's token do not trigger workflows) and the gem still has to be released by hand.
#
# With DRY_RUN=1, it tags locally, without pushing or opening issues.

require_relative 'jsonata_js_helpers'

module JsonataJs
  module_function

  # Tags each commit that syncs a jsonata-js release tag (on jsonata-js master) with the same tag, if this repo does
  # not have it yet. This checks every tag on every run, so tags jsonata-js adds to older commits are picked up too.
  def tag(dry_run: ENV['DRY_RUN'] == '1')
    configure_git unless dry_run
    run('git', 'submodule', 'update', '--init', DIR)
    run('git', '-C', DIR, 'fetch', '--quiet', '--tags', 'origin')
    ours = capture('git', 'tag', '--list').split
    commits = synced_commits
    # The oldest jsonata-js commit synced; the tags before it are from before this port started
    first = capture('git', '-C', DIR, 'merge-base', '--octopus', *commits.keys).strip
    tagged = []
    unmatched = []

    capture('git', '-C', DIR, 'tag', '--list', 'v*').split.each do |name|
      next unless name.match?(/\Av\d+\.\d+\.\d+\z/) && !ours.include?(name)

      upstream = capture('git', '-C', DIR, 'rev-parse', "#{name}^{commit}").strip
      next unless ancestor?(upstream, 'origin/master')

      commit = commits[upstream]
      if commit.nil?
        if !ancestor?(upstream, recorded_commit)
          puts "jsonata-js #{name} is not synced yet"
        elsif ancestor?(first, upstream)
          unmatched << name
        end
      elsif (version = version_at(commit)) != name.delete_prefix('v')
        puts "Not tagging #{name}: #{short(commit)} syncs jsonata-js #{name}, but has version #{version}"
      else
        run('git', 'tag', '--annotate', name, '--message', name, commit)
        run('git', 'push', remote_url, "refs/tags/#{name}") unless dry_run
        report_tag(name, commit, upstream, dry_run)
        tagged << "#{name} (#{short(commit)})"
      end
    end

    # e.g. tags synced as part of a range, before commits were synced one at a time
    puts "No commit syncs jsonata-js #{unmatched.join(', ')}, so they cannot be tagged" if unmatched.any?
    summary = tagged.any? ? "Tagged #{tagged.join(', ')}" : 'No new tags'
    puts summary
    File.write(ENV['GITHUB_STEP_SUMMARY'], "#{summary}\n", :mode => 'a') if ENV['GITHUB_STEP_SUMMARY']
    output(:tags, tagged.map { |t| t.split.first }.join(' '))
  end

  # Opens an issue about a new tag, pinging the code owners, so that it is noticed and the gem can be released
  def report_tag(name, commit, upstream, dry_run)
    title = "Tagged #{name}, syncing jsonata-js #{name}"
    body = <<~MARKDOWN
      #{codeowners.join(' ')}

      jsonata-js released [#{name}](https://github.com/#{REPO}/releases/tag/#{name}), so the commit that syncs it was tagged:

      | | |
      |---|---|
      | Tag | [`#{name}`](#{repo_url}/tree/#{name}) |
      | Commit | #{commit} |
      | jsonata-js commit | #{REPO}@#{upstream} |
      | Gem version | `#{version_at(commit)}` |
      | Changes since the previous tag | #{compare_link(name, commit)} |

      The tag does not release the gem. Release it, and then close this issue.

      Created by the [jsonata-js tags workflow run](#{run_url}).

      #{GENERATED_WITH}
    MARKDOWN

    if dry_run
      puts "--- Issue: #{title}", body
    else
      run('gh', 'issue', 'create', '--title', title, '--body-file', '-', :stdin => body)
    end
  end

  # A link comparing a new tag with the newest tag of this repo before its commit, if there is one
  def compare_link(name, commit)
    previous = `git describe --tags --abbrev=0 #{commit}^ 2>/dev/null`.strip
    previous.empty? ? 'none (first tag)' : "[#{previous}...#{name}](#{repo_url}/compare/#{previous}...#{name})"
  end

  def repo_url
    server, repo = ENV.values_at('GITHUB_SERVER_URL', 'GITHUB_REPOSITORY')
    repo ? "#{server}/#{repo}" : capture('gh', 'repo', 'view', '--json', 'url', '--jq', '.url').strip
  end

  # Maps each jsonata-js commit recorded in this repo's history to the newest commit recording it
  def synced_commits
    commits = capture('git', 'rev-list', 'HEAD').split
    commits.each_slice(500).with_object({}) do |slice, map|
      recorded = capture('git', 'rev-parse', *slice.map { |c| "#{c}:#{DIR}" }).split
      slice.zip(recorded).each { |commit, upstream| map[upstream] ||= commit }
    end
  end

  # Whether the jsonata-js commit a is an ancestor of (or is) b
  def ancestor?(a, b)
    system('git', '-C', DIR, 'merge-base', '--is-ancestor', a, b)
  end
end
