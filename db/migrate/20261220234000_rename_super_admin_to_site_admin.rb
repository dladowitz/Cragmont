class RenameSuperAdminToSiteAdmin < ActiveRecord::Migration[8.1]
  def up
    rename_role("Site Admin", /\Asuper[ -]admin\z/i, "Site Admin")
  end

  def down
    rename_role("Super Admin", /\ASite Admin\z/, "Super admin")
  end

  private

  def rename_role(name, previous_label, label)
    execute "UPDATE roles SET name = #{connection.quote(name)} WHERE slug = 'super_admin'"
    select_rows("SELECT id, (content->'permissions')::text FROM how_tos WHERE NOT public_guide FOR UPDATE").each do |id, json|
      next if json.nil?

      permissions = JSON.parse(json)
      next unless permissions.is_a?(Array) && permissions.any?(previous_label)

      updated = permissions.map { |item| previous_label.match?(item.to_s) ? label : item }.uniq
      connection.execute <<~SQL
        UPDATE how_tos
        SET content = jsonb_set(content, '{permissions}', #{connection.quote(updated.to_json)}::jsonb)
        WHERE id = #{connection.quote(id)}
      SQL
    end
  end
end
