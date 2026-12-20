class AddTechnicalAdminRole < ActiveRecord::Migration[8.1]
  def up
    execute <<~SQL
      INSERT INTO roles (slug, name, created_at, updated_at)
      VALUES ('technical_admin', 'Technical Admin', CURRENT_TIMESTAMP, CURRENT_TIMESTAMP)
      ON CONFLICT (slug) DO NOTHING
    SQL
  end

  def down
    execute "DELETE FROM roles WHERE slug = 'technical_admin' AND NOT EXISTS (SELECT 1 FROM user_roles WHERE role_id = roles.id)"
  end
end
