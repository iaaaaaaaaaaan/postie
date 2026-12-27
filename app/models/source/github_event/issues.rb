class Source::GithubEvent::Issues < Source::GithubEvent
  def sentence
    case outcome
    when "opened", "closed", "reopened"
      "#{sender} #{outcome} issue #{subject}"
    else
      super
    end
  end
end
