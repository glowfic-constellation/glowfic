# frozen_string_literal: true
require 'rake'

RSpec.describe "replies:backfill_rendered_content" do # rubocop:disable RSpec/DescribeClass
  let(:task) { Rake::Task['replies:backfill_rendered_content'] }
  let(:reply) { create(:reply, content: "<b>old</b>") }

  before(:each) do
    Rails.application.load_tasks unless Rake::Task.task_defined?('replies:backfill_rendered_content')
    task.reenable
    stub_const('ENV', ENV.to_h.merge('BACKFILL_SLEEP' => '0'))
  end

  def store(reply, **columns)
    reply.update_columns(columns) # rubocop:disable Rails/SkipsModelValidations
  end

  it "only writes replies whose HTML changes" do
    store(reply, rendered_content: "outdated")
    create(:reply)
    expect(GenerateFlatPostJob).to receive(:enqueue_bulk).once.with(reply.post_id)

    expect { task.invoke }.to output("Done: 2 checked, 1 changed.\n").to_stdout
    expect(reply.reload.current_rendered_content).to eq(Reply.render_content("<b>old</b>", reply.editor_mode))
  end

  it "updates replies from an older render version" do
    store(reply, rendered_content_version: Reply::RENDER_VERSION - 1)
    expect { task.invoke }.to output(/1 changed/).to_stdout
    expect(reply.reload.current_rendered_content).to include("<b>old</b>")
  end

  it "resumes from START_ID" do
    store(reply, rendered_content: "outdated")
    newer = create(:reply, post: reply.post)
    store(newer, rendered_content: "outdated")
    stub_const('ENV', ENV.to_h.merge('START_ID' => reply.id.to_s))

    expect { task.invoke }.to output("Done: 1 checked, 1 changed.\n").to_stdout
    expect(newer.reload.rendered_content).to eq("outdated")
  end

  it "leaves a reply that is edited while it runs alone" do
    store(reply, rendered_content: "outdated")
    allow(Reply).to receive(:render_content).and_wrap_original do |original, content, editor_mode|
      original.call(content, editor_mode).tap do
        Reply.find(reply.id).update!(content: "<b>new</b>") if content == "<b>old</b>"
      end
    end

    expect { task.invoke }.to output(/0 changed/).to_stdout
    expect(reply.reload.current_rendered_content).to include("<b>new</b>")
  end
end
