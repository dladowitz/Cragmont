class RaiseTripIdSequence < ActiveRecord::Migration[8.1]
  def up
    TripIdSequence.ensure_minimum!(connection)
  end

  def down
    raise ActiveRecord::IrreversibleMigration, "Rewinding the trip ID sequence could reuse trip IDs"
  end
end
