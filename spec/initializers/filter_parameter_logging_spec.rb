RSpec.describe "filter_parameters" do # rubocop:disable RSpec/DescribeClass
  let(:filter) { ActiveSupport::ParameterFilter.new(Rails.application.config.filter_parameters) }

  it "hides user-written text from logged params" do
    params = {
      "post"    => { "subject" => "title", "description" => "desc", "content" => "text", "board_id" => "1" },
      "reply"   => { "content" => "text", "audit_comment" => "why", "character_id" => "2" },
      "message" => { "subject" => "hi", "message" => "text", "recipient_id" => "3" },
    }

    expect(filter.filter(params)).to eq(
      "post"    => { "subject" => "[FILTERED]", "description" => "[FILTERED]", "content" => "[FILTERED]", "board_id" => "1" },
      "reply"   => { "content" => "[FILTERED]", "audit_comment" => "[FILTERED]", "character_id" => "2" },
      "message" => "[FILTERED]",
    )
  end

  it "still hides credentials" do
    expect(filter.filter("password" => "x", "user" => { "email" => "x" })).to eq("password" => "[FILTERED]", "user" => { "email" => "[FILTERED]" })
  end
end
