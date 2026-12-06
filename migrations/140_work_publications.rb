# frozen_string_literal: true
Sequel.migration do
  change do
    alter_table(:sites) do
      add_column :work_description, String, text: true, default: '', null: false
      add_column :work_tags, String, text: true, default: '[]', null: false
      add_column :work_visibility, String, default: 'public', null: false
      add_column :work_source_download, TrueClass, default: false, null: false
    end
    create_table(:work_versions) do
      primary_key :id
      foreign_key :site_id, :sites, null: false, on_delete: :cascade
      Integer :number, null: false
      String :storage_key, null: false
      String :note, text: true, default: '', null: false
      Integer :size, null: false
      DateTime :created_at, null: false
      unique [:site_id, :number]
    end
    alter_table(:sites) do
      add_foreign_key :published_work_version_id, :work_versions, on_delete: :set_null
    end
    create_table(:work_grants) do
      primary_key :id
      foreign_key :site_id, :sites, null: false, on_delete: :cascade
      foreign_key :viewer_id, :sites, null: false, on_delete: :cascade
      DateTime :created_at, null: false
      unique [:site_id, :viewer_id]
    end
  end
end
