class Labels::RenameReferencesService
  pattr_initialize [:account!, :old_title!, :new_title!]

  LABEL_ACTIONS = %w[add_label remove_label].freeze

  def perform
    update_rules
    update_macros
    update_folders
  end

  private

  def update_rules
    rules = account.automation_rules
    with_locked_records(with_label_actions(rules).or(rules.where('conditions @> ?', label_condition.to_json))) do |rule|
      rename_actions(rule.actions)
      rename_conditions(rule.conditions)
      next unless rule.changed?

      # Editing a rule discards its pending executions. A label rename preserves their meaning.
      rule.update_columns(actions: rule.actions, conditions: rule.conditions, updated_at: Time.current) # rubocop:disable Rails/SkipsModelValidations
    end
  end

  def update_macros
    with_locked_records(with_label_actions(account.macros)) do |macro|
      rename_actions(macro.actions)
      macro.save! if macro.changed?
    end
  end

  def update_folders
    folders = account.custom_filters.where('query @> ?', { payload: label_condition }.to_json)
    with_locked_records(folders) do |folder|
      rename_conditions(folder.query['payload'])
      # Run unread-count cache callbacks even when the owner is at the folder creation limit.
      folder.save!(validate: false) if folder.changed?
    end
  end

  def label_condition
    [{ attribute_key: 'labels', values: [old_title] }]
  end

  def with_label_actions(scope)
    add, remove = LABEL_ACTIONS.map { |name| [{ action_name: name, action_params: [old_title] }].to_json }
    scope.where('actions @> ? OR actions @> ?', add, remove)
  end

  def with_locked_records(scope)
    scope.find_each do |record|
      record.with_lock { yield record }
    end
  end

  def rename_actions(actions)
    actions.each do |action|
      replace_title(action['action_params']) if LABEL_ACTIONS.include?(action['action_name'])
    end
  end

  def rename_conditions(conditions)
    Array(conditions).each do |condition|
      next unless condition['attribute_key'] == 'labels' && condition['custom_attribute_type'].blank?

      replace_title(condition['values'])
    end
  end

  def replace_title(values)
    return unless values.is_a?(Array) && values.include?(old_title)

    values.map! { |value| value == old_title ? new_title : value }
  end
end
