# Asks the user before a coding agent changes a user journey that they approved, or this guard. A file is approved once it
# is on main, so a new journey can be written and run without a question.
#
# An edit is asked about before it happens. A shell command can change a file in more ways than its text tells, so what
# one did is asked about before it leaves this computer, with a push or a pull request.
require "json"
require "open3"

Encoding.default_external = Encoding.default_internal = Encoding::UTF_8

GUARDED = %w[
  test/system/journeys test/test_helpers/journey_test_helper.rb test/test_helpers/github_repository.rb
  .claude/hooks .claude/settings.json
]
SENDS = /\bgit\b(?![^;&|\n]*\sstash\b)[^;&|\n]*\spush\b|\bgh\s+pr\s+(?:create|merge|ready)\b/

def git(directory, *arguments)
  output, status = Open3.capture2("git", "-C", directory, *arguments, err: File::NULL)
  status.success? ? output : ""
end

def repository_of(directory) = git(directory, "rev-parse", "--path-format=absolute", "--git-common-dir")

# The path of a file within its worktree, when it is on main in this repository.
def approved_path(file)
  directory = File.dirname(file)
  directory = File.dirname(directory) until File.directory?(directory)
  return unless repository_of(directory) == repository_of(__dir__)

  path = File.join(git(directory, "rev-parse", "--show-prefix").chomp, file.delete_prefix(directory)).delete_prefix("/")
  path unless git(directory, "ls-tree", "--full-tree", "origin/main", "--", path).empty? || GUARDED.none? { |guarded| "#{path}/".start_with?("#{guarded}/") }
end

# What a worktree changed or deleted since it left main, committed or not, but for what main has too by now.
def changes_in(worktree)
  start = git(worktree, "merge-base", "HEAD", "origin/main").chomp
  return [] if start.empty?

  [ [ "HEAD" ], [ "--cached" ], [] ].flat_map do |state|
    [ start, "origin/main" ].map do |commit|
      git(worktree, "diff", "--name-only", "--no-renames", "--diff-filter=a", *(state - [ "HEAD" ]), commit, *(state & [ "HEAD" ]), "--", *GUARDED).lines(chomp: true)
    end.reduce(:&)
  end.uniq.map { |path| File.join(worktree, path) }
end

call = JSON.parse($stdin.read)
input = call["tool_input"]

question =
  if call["tool_name"] == "Bash"
    if input["command"].match?(SENDS)
      worktrees = git(__dir__, "worktree", "list", "--porcelain").scan(/^worktree (.+)$/).flatten
      changes = worktrees.select { |worktree| File.exist?(File.join(worktree, ".git")) }.flat_map { |worktree| changes_in(worktree) }
      "An approved user journey, or what guards it, changed: #{changes.join(", ")}. Send the change on?" if changes.any?
    end
  elsif (path = approved_path(File.expand_path(input["file_path"] || input["notebook_path"], call["cwd"])))
    "#{path} is an approved user journey, or guards one. Change it?"
  end

puts JSON.generate(hookSpecificOutput: { hookEventName: "PreToolUse", permissionDecision: "ask", permissionDecisionReason: question }) if question
