# A redirect says by dom_id what its notice is about: `notice: "Saved GitHub.", about: dom_id(source, :change)`. A page names
# what it shows of its own accord, where it shows it. Where the two are the same, nobody has to see the notice. It is still
# there for a screen reader, unless a scene of a first run says the news in a line that is live: that one names it in
# `content_for :says`. A notice about anything else, or about nil, is there for everyone, but for one of a deletion whose row is in
# sight, see stand_in_controller.js.
module NoticesHelper
  # Name only what a person sees where they clicked, or else on the first screen, in words that were not there before: also
  # on a phone, with thirty of each, and whatever they changed.
  def shows(*names)
    content_for :shows, " #{names.join(" ")}"
  end

  def about_named?(list)
    content_for(list).to_s.split.include?(flash[:about])
  end
end
