class Source::GithubEvent::WorkflowRun < Source::GithubEvent
  FAILURES = %w[ failure startup_failure timed_out ]

  # GitHub calls a run that failed completed.
  def outcome
    if action == "completed" && failed?
      "failed"
    else
      super
    end
  end

  def sentence
    if outcome == "failed"
      with_detail failure, text("workflow_run", "display_title")
    else
      super
    end
  end

  private
    def failed?
      text("workflow_run", "conclusion").in?(FAILURES)
    end

    def failure
      if branch
        "#{workflow} failed on #{branch}"
      else
        "#{workflow} failed"
      end
    end

    def workflow
      text("workflow_run", "name") || "A workflow"
    end

    # GitHub writes the branch of a fork as mina:main.
    def branch
      name = text("workflow_run", "head_branch")
      home = text("workflow_run", "head_repository", "full_name")

      if name && home && home != repository
        "#{home.split("/").first}:#{name}"
      else
        name
      end
    end
end
