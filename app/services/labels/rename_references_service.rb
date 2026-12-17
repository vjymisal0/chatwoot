class Labels::RenameReferencesService
  pattr_initialize [:account!, :old_title!, :new_title!]

  LABEL_ACTIONS = %w[add_label remove_label].freeze

  def perform
    rules = account.automation_rules
    update_records(with_label_actions(rules).or(rules.where('conditions @> ?', label_condition.to_json))) do |rule|
      rename_actions(rule.actions)
      rename_conditions(rule.conditions)
    end

    update_records(with_label_actions(account.macros)) { |macro| rename_actions(macro.actions) }

    folders = account.custom_filters.where('query @> ?', { payload: label_condition }.to_json)
    update_records(folders) { |folder| rename_conditions(folder.query['payload']) }
  end

  private

  def label_condition
    [{ attribute_key: 'labels', values: [old_title] }]
  end

  def with_label_actions(scope)
    add, remove = LABEL_ACTIONS.map { |name| [{ action_name: name, action_params: [old_title] }].to_json }
    scope.where('actions @> ? OR actions @> ?', add, remove)
  end

  def update_records(scope)
    scope.find_each do |record|
      record.with_lock do
        yield record
        persist_reference_changes(record) if record.changed?
      end
    end
  end

  def persist_reference_changes(record)
    if record.is_a?(AutomationRule)
      # Editing a rule discards its pending executions. A label rename preserves their meaning.
      record.update_columns(actions: record.actions, conditions: record.conditions, updated_at: Time.current) # rubocop:disable Rails/SkipsModelValidations
    else
      # Run folder cache callbacks even when an existing folder is at its owner's creation limit.
      record.save!(validate: false)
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
