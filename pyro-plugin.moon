{
  name: "adventure"
  version: "0.2.0"
  description: "pyro-adventure — Multi-style point-and-click adventure middleware with external plugin pack discovery"
  author: "movablecode"
  min_pyro: "0.8.9"
  entry: "init.lua"
  vm: "main"
  standalone: true

  activation: {
    on_command: {
      "adv:play"
    }
  }

  commands: {
    { id: "adv:play", desc: "Adventure: Play / Launch Pack" }
  }

  permissions: {
    fs: true
  }
}
