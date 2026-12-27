class Source::GithubEvent::Ping < Source::GithubEvent
  def sentence
    if organization && !repository
      "#{sender} connected GitHub for #{organization}"
    else
      "#{sender} connected GitHub"
    end
  end

  private
    def organization
      text("organization", "login")
    end
end
