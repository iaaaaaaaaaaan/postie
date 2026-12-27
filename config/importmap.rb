# Pin npm packages by running ./bin/importmap

pin "application"
pin "pill_text"
pin "refresh"
pin "second_press"
pin "time_zone"
pin "under_way"
pin "@hotwired/turbo-rails", to: "turbo.min.js"
pin "@hotwired/stimulus", to: "stimulus.min.js"
pin "@hotwired/stimulus-loading", to: "stimulus-loading.js"
pin_all_from "app/javascript/controllers", under: "controllers"
