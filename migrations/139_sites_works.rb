# frozen_string_literal: true

Sequel.migration do
  up do
    add_column :sites, :is_work, TrueClass, default: false, null: false
    add_column :sites, :is_published, TrueClass, default: true, null: false
    add_column :sites, :published_at, Time
    add_index :sites, [:is_work, :is_published], name: :sites_is_work_published_index
    add_index :sites, [:parent_site_id, :is_work], name: :sites_parent_is_work_index
  end

  down do
    drop_index :sites, [:parent_site_id, :is_work], name: :sites_parent_is_work_index
    drop_index :sites, [:is_work, :is_published], name: :sites_is_work_published_index
    drop_column :sites, :published_at
    drop_column :sites, :is_published
    drop_column :sites, :is_work
  end
end
