class Source::GithubEvent::Issues < Source::GithubEvent
  def sentence
    case outcome
    when "opened", "closed", "reopened"
      "#{sender} #{outcome} issue #{number_and_title}"
    else
      super
    end
  end
end
