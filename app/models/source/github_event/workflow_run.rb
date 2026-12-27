class Source::GithubEvent::WorkflowRun < Source::GithubEvent
  FAILURES = %w[ failure startup_failure timed_out ]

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

    def branch
      if head_branch && from_a_fork?
        "#{owner_of_the_fork}:#{head_branch}"
      else
        head_branch
      end
    end

    def head_branch
      text("workflow_run", "head_branch")
    end

    def from_a_fork?
      head_repository && head_repository != repository
    end

    def owner_of_the_fork
      head_repository.split("/").first
    end

    def head_repository
      text("workflow_run", "head_repository", "full_name")
    end
end
