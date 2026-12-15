include "root" {
  path = find_in_parent_folders("root.hcl")
}

include "recipe" {
  path = "${dirname(find_in_parent_folders("root.hcl"))}/_envcommon/subnet-nsg-association.hcl"
}
