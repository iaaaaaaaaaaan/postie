class ReplaceTemplateWithTransformOnConnections < ActiveRecord::Migration[8.1]
  # The message that new connections had, as a flow: "New event from *<source>*: <View, a link to the event>".
  STARTER = { mode: "visual", steps: [ { id: "s1", type: "send", fields: { text: [
    { t: "text", text: "New event from *" },
    { t: "value", value: { path: "source.name", fns: [] } },
    { t: "text", text: "*: " },
    { t: "value", value: { path: "event.url", fns: [ { fn: "link", url: { path: "event.url", fns: [] }, text: "View" } ] } }
  ] } } ] }

  TEMPLATE = "New event from *{{ source.name }}*: <{{ event.url }}|View>"

  def up
    add_column :connections, :transform, :jsonb
    execute "UPDATE connections SET transform = #{connection.quote(STARTER.to_json)}"
    change_column_null :connections, :transform, false
    remove_column :connections, :template
  end

  def down
    add_column :connections, :template, :text
    execute "UPDATE connections SET template = #{connection.quote(TEMPLATE)}"
    change_column_null :connections, :template, false
    remove_column :connections, :transform
  end
end
