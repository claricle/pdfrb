# frozen_string_literal: true

require "spec_helper"
require "stringio"

RSpec.describe Pdfrb::Source::ObjectReader do
  it "recovers shifted object offsets in strict mode" do
    original = Pdfrb::Document.new
    original.pages.add.canvas.text("Hello", at: [10, 10], font: original.fonts.add("Helvetica"), size: 12)
    io = StringIO.new
    original.write(io: io)
    source = io.string.sub(/^xref\n.*?(?=^trailer)/m) do |table|
      table.gsub(/^(\d{10})( \d{5} n)/) { format("%010d%s", Regexp.last_match(1).to_i + 2, Regexp.last_match(2)) }
    end
    document = Pdfrb::Document.new(io: StringIO.new(source), config: { "source.recover_malformed" => false })

    expect(document.pages.map(&:decoded_content).first).to include("(Hello) Tj")
  end

  describe "an oversized stream length beside a self-referencing length" do
    let(:content) { "BT /F1 12 Tf 10 10 Td (Hi) Tj ET" }
    let(:source) do
      objects = [
        "<< /Type /Catalog /Pages 2 0 R >>",
        "<< /Type /Pages /Kids [3 0 R] /Count 1 >>",
        "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 100 100] " \
        "/Resources << /Font << /F1 5 0 R >> >> /Contents 4 0 R >>",
        "<< /Length 999999999999 >>\nstream\n#{content}\nendstream",
        "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>",
        "<< /Length 6 0 R >>\nstream\nabc\nendstream",
      ]
      pdf = +"%PDF-1.7\n"
      offsets = objects.each_with_index.map do |body, index|
        offset = pdf.bytesize
        pdf << "#{index + 1} 0 obj\n#{body}\nendobj\n"
        offset
      end
      xref_offset = pdf.bytesize
      pdf << "xref\n0 7\n0000000000 65535 f \n"
      offsets.each { |offset| pdf << format("%010d 00000 n \n", offset) }
      pdf << "trailer\n<< /Size 7 /Root 1 0 R >>\nstartxref\n#{xref_offset}\n%%EOF\n"
    end
    let(:document) do
      Pdfrb::Document.new(io: StringIO.new(source),
                          config: { "source.recover_malformed" => recover })
    end
    let(:recover) { false }

    def expect_length_error(&block)
      expect(&block)
        .to raise_error(Pdfrb::SyntaxError, "declared stream length exceeds remaining source bytes") { |error|
          expect(error.source_position).to eq(source.index(content))
        }
    end

    it "preserves the positioned syntax error when resolving page contents in strict mode" do
      expect_length_error { document.pages.first[:Contents] }
    end

    it "preserves the positioned syntax error when decoding page contents in strict mode" do
      expect_length_error { document.pages.first.decoded_content }
    end

    it "preserves the positioned syntax error when extracting text in strict mode" do
      expect_length_error { Pdfrb::Task::ExtractText.call(document) }
    end

    it "preserves the positioned syntax error when extracting a single page in strict mode" do
      expect_length_error { Pdfrb::Task::ExtractText.call_single_page(document.pages.first) }
    end

    context "with recovery enabled" do
      let(:recover) { true }

      it "decodes the oversized stream without resolving the neighbouring object" do
        expect(document.pages.first.decoded_content).to eq(content)
      end

      it "extracts the stream's text" do
        expect(Pdfrb::Task::ExtractText.call(document)).to eq(["Hi"])
        expect(Pdfrb::Task::ExtractText.call_single_page(document.pages.first)).to eq("Hi")
      end
    end
  end
end
