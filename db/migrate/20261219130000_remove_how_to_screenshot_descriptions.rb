class RemoveHowToScreenshotDescriptions < ActiveRecord::Migration[8.1]
  def up
    execute <<~SQL
      UPDATE how_tos
      SET content = jsonb_set(content, '{steps}', (
        SELECT jsonb_agg(step - 'alt' ORDER BY position)
        FROM jsonb_array_elements(content->'steps') WITH ORDINALITY AS steps(step, position)
      ))
      WHERE jsonb_path_exists(content, '$.steps[*].alt')
    SQL
  end

  def down
    raise ActiveRecord::IrreversibleMigration, "Removed screenshot descriptions cannot be reconstructed."
  end
end
