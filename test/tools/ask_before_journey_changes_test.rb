require "test_helper"
require "open3"

class AskBeforeJourneyChangesTest < ActiveSupport::TestCase
  GUARD = ".claude/hooks/ask-before-journey-changes.rb"
  JOURNEYS = "test/system/journeys"
  JOURNEY = "#{JOURNEYS}/first_message_test.rb"
  HELPERS = %w[ test/test_helpers/journey_test_helper.rb test/test_helpers/github_repository.rb ]

  setup do
    @repository = File.realpath(Dir.mktmpdir)
    git "init", "--quiet", "--initial-branch=main"
    { "user.name" => "Ada", "user.email" => "ada@example.com", "commit.gpgsign" => "false" }.each { |name, value| git "config", name, value }
    write "app/models/event.rb", "code\n"
    save "Begin"
    { JOURNEY => "approved\n", **HELPERS.index_with("a helper\n"), "test/system/events_test.rb" => "a test\n", ".claude/settings.json" => "{}\n", GUARD => Rails.root.join(GUARD).read }.each { |path, text| write path, text }
    save "Approve a journey"
    approve
  end

  teardown { FileUtils.remove_entry @repository }

  test "an edit of an approved journey or the guard asks first" do
    git "worktree", "add", "--quiet", "-b", "feat/other", other = "#{@repository}/.claude/worktrees/other"

    [ JOURNEY, *HELPERS, ".claude/settings.json", GUARD ].each do |path|
      assert_match path, question("Edit", file_path: "#{@repository}/#{path}")
      assert_match path, question("Write", file_path: path)
      assert_match path, question("Edit", file_path: "#{other}/#{path}", cwd: Dir.tmpdir)
    end
  end

  test "an edit of anything else asks nothing" do
    write "#{JOURNEYS}/second_test.rb", "a draft"
    git "init", "--quiet", elsewhere = "#{@repository}/tmp/elsewhere"
    write "tmp/elsewhere/#{JOURNEY}", "of another repository"

    [ "app/models/event.rb", "test/system/events_test.rb", "#{JOURNEYS}/second_test.rb", "#{JOURNEYS}/new/third_test.rb", "#{elsewhere}/#{JOURNEY}", "/nowhere/#{JOURNEY}" ].each { |path| assert_nil question("Edit", file_path: path), path }
  end

  test "a journey that a shell command changed is asked about before it is sent on, however the command did it" do
    git "switch", "--quiet", "--create", "side"
    write JOURNEY, "changed on the side\n"
    save "Change a journey"
    git "switch", "--quiet", "main"

    [
      "echo changed > #{JOURNEY}", "rm #{JOURNEY}", "git rm -q #{JOURNEY} && git commit -qm x", "git mv #{JOURNEY} #{JOURNEYS}/renamed_test.rb", "chmod +x #{JOURNEY}",
      "python3 - <<'PY'\np=\"#{JOURNEY}\"\ns=open(p).read().replace(\"approved\",\"changed\")\nopen(p,\"w\").write(s)\nPY\ngit commit -qam x",
      "F=#{JOURNEY}; perl -pi -e 's/approved/changed/' $F; git commit -qam x",
      "grep -rl approved test app | xargs perl -pi -e 's/approved/changed/' && git add -A && git commit -qm x",
      "echo changed > #{JOURNEY} && git add test && git restore --worktree --source=main test",
      "echo changed > #{JOURNEY} && git commit -qam x && git restore --source=HEAD~1 --staged --worktree test",
      "git checkout side -- . && git commit -qm x", "git cherry-pick side", "git merge -q side"
    ].each do |command|
      start = git("rev-parse", "HEAD")
      shell command
      assert_match JOURNEY, question("Bash", command: "git push"), command
      git "reset", "--quiet", "--hard", start
      git "clean", "--quiet", "--force", "-d"
    end
    assert_nil question("Bash", command: "git push")
  end

  test "each command that sends a change on asks" do
    shell "echo changed > #{JOURNEY}"

    [ "git push", "git -C #{@repository} push -q --force-with-lease origin HEAD:side", "git commit -qam x && git push", "cd . && gh pr create --fill", "gh pr merge 1 --squash" ].each { |command| assert question("Bash", command:), command }
  end

  test "a change in another worktree is asked about, wherever the command runs" do
    git "worktree", "add", "--quiet", "-b", "feat/other", "#{@repository}/.claude/worktrees/other"
    shell "cd .claude/worktrees/other && echo changed > #{JOURNEY} && git commit -qam x"

    assert_match ".claude/worktrees/other/#{JOURNEY}", question("Bash", command: "cd .claude/worktrees/other && git push", cwd: Dir.tmpdir)
    FileUtils.remove_entry "#{@repository}/.claude/worktrees/other"
    assert_nil question("Bash", command: "git push")
  end

  test "work that sends no changed journey on asks nothing" do
    shell "echo 'a draft' > #{JOURNEYS}/second_test.rb && git add test && git commit -qm 'Add #{JOURNEYS}/second_test.rb'"
    [ "git push", "gh pr create --body 'Adds #{JOURNEYS}/second_test.rb'" ].each { |command| assert_nil question("Bash", command:), command }

    shell "echo changed > #{JOURNEY}"
    [ "bin/rails test #{JOURNEYS} > out.txt 2>&1", "time bin/rails test:system", "cat #{JOURNEY}", "git diff -- #{JOURNEYS}", "git commit -am x", "git stash push", "gh pr view 1" ].each { |command| assert_nil question("Bash", command:), command }
  end

  test "a branch that is older than a journey, took in how main changed it, or is on main by now asks nothing" do
    git "worktree", "add", "--quiet", "-b", "feat/older", "#{@repository}/.claude/worktrees/older", "main~1"
    git "switch", "--quiet", "--create", "feat/newer", "main"
    git "switch", "--quiet", "--create", "feat/changed", "main"
    write JOURNEY, "approved anew\n"
    save "Approve another version"
    assert question("Bash", command: "git push")
    git "switch", "--quiet", "main"
    git "merge", "--quiet", "--squash", "feat/changed"
    save "Approve another version (#1)"
    approve
    git "switch", "--quiet", "feat/changed"
    assert_nil question("Bash", command: "git push")
    git "switch", "--quiet", "feat/newer"
    assert_nil question("Bash", command: "git push")
    git "merge", "--quiet", "main"
    assert_nil question("Bash", command: "git push")
  end

  test "text in any language passes, whatever the locale of the shell" do
    assert_nil question("Bash", command: "git commit -m 'é' && git push", environment: { "LANG" => "C", "LC_ALL" => "C" })
  end

  test "nothing is asked before main is known" do
    git "update-ref", "-d", "refs/remotes/origin/main"

    assert_nil question("Edit", file_path: JOURNEY)
    assert_nil question("Bash", command: "git push")
  end

  private
    # What the guard asks before a call, or nil when it asks nothing.
    def question(tool, cwd: @repository, environment: {}, **input)
      call = JSON.generate(hook_event_name: "PreToolUse", tool_name: tool, tool_input: input, cwd:)
      output, status = Open3.capture2e(environment, RbConfig.ruby, "--disable-gems", "#{@repository}/#{GUARD}", stdin_data: call, chdir: cwd)
      assert_predicate status, :success?, output
      return if output.empty?

      decision = JSON.parse(output)["hookSpecificOutput"]
      assert_equal [ "PreToolUse", "ask" ], decision.values_at("hookEventName", "permissionDecision")
      decision["permissionDecisionReason"]
    end

    def shell(command)
      output, status = Open3.capture2e("bash", "-c", command, chdir: @repository)
      assert_predicate status, :success?, "#{command}\n#{output}"
    end

    def write(path, text)
      file = Pathname(@repository).join(path)
      file.dirname.mkpath
      file.write text
    end

    def save(message)
      git "add", "."
      git "commit", "--quiet", "--message", message
    end

    def approve = git("update-ref", "refs/remotes/origin/main", "HEAD")

    def git(*arguments)
      output, status = Open3.capture2e("git", "-C", @repository, *arguments)
      assert_predicate status, :success?, output
      output.chomp
    end
end
