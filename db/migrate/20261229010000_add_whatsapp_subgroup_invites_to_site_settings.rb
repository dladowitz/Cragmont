class AddWhatsappSubgroupInvitesToSiteSettings < ActiveRecord::Migration[8.1]
  def change
    add_column :site_settings, :whatsapp_subgroup_invites, :jsonb, null: false, default: {}
  end
end
