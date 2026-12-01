class AddRegionToCities < ActiveRecord::Migration[8.1]
  def change
    add_column :cities, :region, :string
  end
end
