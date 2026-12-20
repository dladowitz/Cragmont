class SeparateHowToPublicationStatus < ActiveRecord::Migration[8.1]
  PARTICIPANT_PERMISSIONS = <<~TEXT.squish
    Super admins and trip admins can add participants to any non-deleted camping trip.
    A campsite coordinator can do this only on their assigned trip. The same permission
    covers both fee choices and emailing the completion link. Finance access alone
    allows viewing the trip and managing payments, but does not allow adding participants.
    Only super admins and trip admins can change the coordinator in the trip editor.
    The fee waiver in step 4 can also change that assignment.
  TEXT
  PARTICIPANT_ROLES = [ "Super admin", "Trip admin", "Campsite coordinator" ].freeze

  def up
    execute "LOCK TABLE how_tos IN ACCESS EXCLUSIVE MODE"
    if select_value("SELECT EXISTS (SELECT 1 FROM how_tos WHERE published IS NOT NULL AND draft IS DISTINCT FROM published)")
      raise "Resolve separate unpublished How-To edits before changing publication status storage."
    end

    rename_column :how_tos, :draft, :content
    execute "ALTER TABLE how_tos ALTER COLUMN published TYPE boolean USING (published IS NOT NULL)"
    change_column_default :how_tos, :published, false
    change_column_null :how_tos, :published, false
    convert_permissions do |content|
      case content["permissions"]
      when PARTICIPANT_PERMISSIONS
        step = content.fetch("steps").first
        step["text"] = "#{PARTICIPANT_PERMISSIONS}\n\n#{step.fetch('text')}"
        content["permissions"] = PARTICIPANT_ROLES
      when nil, ""
        content["permissions"] = []
      else
        raise "Review unrecognized How-To permissions before migrating."
      end
    end
  end

  def down
    convert_permissions do |content|
      step = content.fetch("steps").first
      if content["permissions"] == PARTICIPANT_ROLES && step["text"].start_with?("#{PARTICIPANT_PERMISSIONS}\n\n")
        step["text"] = step["text"].delete_prefix("#{PARTICIPANT_PERMISSIONS}\n\n")
        content["permissions"] = PARTICIPANT_PERMISSIONS
      else
        content["permissions"] = content["permissions"].join(" or ")
      end
    end
    change_column_null :how_tos, :published, true
    change_column_default :how_tos, :published, nil
    execute "ALTER TABLE how_tos ALTER COLUMN published TYPE jsonb USING (CASE WHEN published THEN content END)"
    rename_column :how_tos, :content, :draft
  end

  private

  def convert_permissions
    select_rows("SELECT id, content::text, published FROM how_tos").each do |id, json, published|
      content = JSON.parse(json)
      yield content
      raise "Published article needs permissions" if published && content["permissions"].blank?

      connection.execute "UPDATE how_tos SET content = #{connection.quote(content.to_json)} WHERE id = #{connection.quote(id)}"
    end
  end
end
