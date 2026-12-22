require "../spec_helper"

describe Driver do
  it "should register duckdb name" do
    DB.driver_class("duckdb").should eq(DuckDB::Driver)
  end

  it "should use database option as file to open" do
    with_db do |db|
      db.checkout.should be_a(DuckDB::Connection)
      File.exists?(DB_FILENAME).should be_true
    end
  end

  it "exposes its registered driver name" do
    with_cnn do |cnn|
      cnn.driver_name.should eq("duckdb")
    end
  end

  it "reports the linked engine and its version" do
    with_cnn do |cnn|
      version = cnn.scalar("SELECT version()")
      DuckDB.engine_version.should eq(version)
      cnn.server_name.should eq("DuckDB")
      cnn.server_version.should eq(version)
    end
  end

  describe "DuckDB configuration" do
    it "should accept duckdb configuration params" do
      ["nulls_first", "nulls_last"].each do |value|
        with_db "null_order=#{value}" do |db|
          config = db.scalar "SELECT current_setting('null_order')"
          config.as(String).downcase.should eq value.downcase
        end
      end
    end

    it "should raise an exception on invalid duckdb configuration params" do
      expect_raises(DuckDB::Exception) do
        value = "invalid"
        with_db "null_order=#{value}" do |db|
          config = db.scalar "SELECT current_setting('null_order')"
        end
      end
    end
  end
end
