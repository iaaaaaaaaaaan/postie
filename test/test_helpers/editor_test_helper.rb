# What a person does in the editor of a connection in a window of this width. Below 900px it shows one pane at a time.
module EditorTestHelper
  def show_pane(name, width)
    find(".editor-tabs [role=tab]", text: name).click if width < 900
  end

  # Each end is chosen in the pane that it is about.
  def join_ends(width, source: nil, destination: nil)
    { "Input" => [ "Source", source ], "Output" => [ "Destination", destination ] }.each do |pane, (end_of_it, name)|
      next unless name

      show_pane pane, width
      select name, from: end_of_it
    end
    show_pane "Transform", width
  end

  # On a phone, what a person seldom does with a connection is behind the dots.
  def press_in_head(name, width)
    find(".page-header summary").click if width < 768
    within(".page-header") { click_on name }
  end
end
