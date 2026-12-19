module WatchParams
  private
    def watch_params
      params.expect(watch: [ :name, :url, :every, :items_path, :id_path, :sign_in, *Watch::SignIn::FIELDS.values.flatten ])
    end
end
