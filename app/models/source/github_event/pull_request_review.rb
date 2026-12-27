class Source::GithubEvent::PullRequestReview < Source::GithubEvent
  def sentence
    if outcome == "submitted"
      submitted
    else
      super
    end
  end

  private
    def submitted
      case text("review", "state")
      when "approved"
        "#{sender} approved pull request #{subject}"
      when "changes_requested"
        "#{sender} asked for changes in pull request #{subject}"
      else
        "#{sender} reviewed pull request #{subject}"
      end
    end
end
