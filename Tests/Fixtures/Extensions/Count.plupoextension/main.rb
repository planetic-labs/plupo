#!/usr/bin/env ruby
require "json"
request = JSON.parse(STDIN.read)
puts JSON.generate(status: "success", items: [{type: "text", text: request.fetch("items").length.to_s}])
