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
        "#{sender} approved pull request #{number_and_title}"
      when "changes_requested"
        "#{sender} asked for changes in pull request #{number_and_title}"
      else
        "#{sender} reviewed pull request #{number_and_title}"
      end
    end
end
