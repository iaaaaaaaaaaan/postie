class Source::GithubEvent::Release < Source::GithubEvent
  def sentence
    if outcome == "published"
      "#{sender} released #{title}"
    else
      super
    end
  end

  private
    def title
      text("release", "name") || text("release", "tag_name")
    end
end
