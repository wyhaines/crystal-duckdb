module DuckDB
  VERSION = "0.4.0"

  # Version of the linked DuckDB library, such as "v1.5.6".
  def self.engine_version : String
    String.new(LibDuckDB.library_version)
  end
end
