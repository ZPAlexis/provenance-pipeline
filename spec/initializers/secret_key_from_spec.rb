require "rails_helper"

# Production's secret when SECRET_KEY_BASE isn't set (5a): a file kept with the record, made on the first start.
RSpec.describe "ProvenancePipeline::Application.secret_key_from" do
  let(:dir) { Pathname.new(Dir.mktmpdir) }
  let(:path) { dir.join("storage/secret_key_base") }

  after { FileUtils.rm_rf(dir) }

  def secret_key_from(file) = ProvenancePipeline::Application.secret_key_from(file)

  it "makes a new random secret the first time, readable by its owner alone, and reads the same one after" do
    first = secret_key_from(path)

    expect(first).to match(/\A\h{128}\z/)
    expect(path.stat.mode & 0o777).to eq(0o600)
    expect(secret_key_from(path)).to eq(first)
    expect(dir.join("storage").children).to eq([ path ]) # the draft it was written to is gone
    expect(secret_key_from(dir.join("other"))).not_to eq(first)
  end

  # The server and the MCP server through docker exec, starting together: the second finds the first's in place.
  it "reads the one already in place when another process made it first" do
    allow(File).to receive(:link).and_wrap_original do |link, draft, target|
      File.write(target, "a" * 128)
      link.call(draft, target)
    end

    expect(secret_key_from(path)).to eq("a" * 128)
    expect(dir.join("storage").children).to eq([ path ])
  end

  it "refuses an empty file rather than signing with nothing" do
    FileUtils.mkdir_p(path.dirname)
    path.write("\n")

    expect { secret_key_from(path) }.to raise_error(ArgumentError, /is empty: remove it/)
  end
end
