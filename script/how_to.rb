# Local authoring companion. See docs/how_tos/README.md.
require "yaml"

abort "Local development only" unless Rails.env.development?
action, id, version, path = ARGV
case action
when "new", "revise"
  path = id if action == "new"
  how_to = action == "new" ? HowTo.new : HowTo.admin_guides.find(id)
  source = Pathname(path).realpath
  data = YAML.safe_load_file(source, symbolize_names: true)
  steps = data.fetch(:steps).map do |step|
    filename = step.delete(:file)
    if filename
      image = source.dirname.join(filename).realpath
      abort "Keep screenshots beside the article file" unless image.dirname == source.dirname
      step[:upload] = StringIO.new(image.binread)
    end
    step
  end
  how_to.save_content!(title: data.fetch(:title), permissions: data[:permissions],
    steps: steps, version: action == "new" ? 0 : version)
when "inspect"
  how_to = HowTo.admin_guides.find(id)
  puts how_to.content.to_yaml
when "publish"
  how_to = HowTo.admin_guides.find(id)
  how_to.publish!(version: version)
when "move-to-draft"
  how_to = HowTo.admin_guides.find(id)
  how_to.move_to_draft!(version: version)
else
  abort "Use new FILE, inspect ID, revise ID VERSION FILE publish ID VERSION or move-to-draft ID VERSION"
end
routes = Rails.application.routes.url_helpers
path = how_to.published? ? routes.admin_how_to_path(how_to) : routes.preview_admin_how_to_path(how_to)
puts "#{how_to.status} · #{path} · version #{how_to.lock_version}"
