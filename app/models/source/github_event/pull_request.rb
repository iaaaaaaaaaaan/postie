class Source::GithubEvent::PullRequest < Source::GithubEvent
  # GitHub calls a merge closed.
  def outcome
    if action == "closed" && merged?
      "merged"
    else
      super
    end
  end

  def sentence
    case outcome
    when "opened"
      opened
    when "closed", "reopened", "merged"
      "#{sender} #{outcome} pull request #{subject}"
    else
      super
    end
  end

  private
    def opened
      if draft?
        "#{sender} opened draft pull request #{subject}"
      else
        "#{sender} opened pull request #{subject}"
      end
    end

    def merged?
      value_at("pull_request", "merged") == true
    end

    def draft?
      value_at("pull_request", "draft") == true
    end
end
