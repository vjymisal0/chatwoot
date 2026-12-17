require 'rails_helper'

describe Labels::UpdateService do
  let(:account) { create(:account) }
  let(:label) { create(:label, account: account, title: 'vip') }
  let(:label_condition) { { 'attribute_key' => 'labels', 'filter_operator' => 'equal_to', 'values' => %w[vip support], 'query_operator' => nil } }
  let(:add_label) { { 'action_name' => 'add_label', 'action_params' => %w[vip support] } }

  def rename_label
    perform_enqueued_jobs(only: Labels::UpdateJob) { label.update!(title: 'vip-customer') }
  end

  it 'runs a saved automation with the renamed label' do
    rule = create(:automation_rule, account: account, event_name: 'message_created', execution_delay: 60,
                                    actions: [add_label], conditions: [label_condition])
    conversation = create(:conversation, account: account)
    pending = create(:automation_rule_pending_execution, account: account, conversation: conversation, automation_rule: rule)

    rename_label
    AutomationRules::ActionService.new(rule.reload, account, conversation).perform

    expect(conversation.reload.label_list).to contain_exactly('vip-customer', 'support')
    expect(rule.conditions.first['values']).to eq(%w[vip-customer support])
    expect(rule.pending_executions).to include(pending)
  end

  it 'updates label actions in macros and preserves other parameters and accounts' do
    note = { 'action_name' => 'add_private_note', 'action_params' => ['vip'] }
    remove_label = { 'action_name' => 'remove_label', 'action_params' => %w[vip-old vip] }
    macro = create(:macro, account: account, actions: [remove_label, note])
    other_macro = create(:macro, actions: [remove_label])

    rename_label

    expect(macro.reload.actions).to eq([remove_label.merge('action_params' => %w[vip-old vip-customer]), note])
    expect(other_macro.reload.actions).to eq([remove_label])
  end

  it 'updates only label conditions in a saved conversation folder' do
    content = label_condition.merge('attribute_key' => 'content', 'values' => ['vip'])
    folder = create(:custom_filter, account: account, query: { payload: [label_condition, content] })
    stub_const('Limits::MAX_CUSTOM_FILTERS_PER_USER', 1)

    rename_label

    expect(folder.reload.query['payload']).to eq([label_condition.merge('values' => %w[vip-customer support]), content])
  end
end
