# Public discussion group. No user input can select the group or the role.
class ClubEmailGroup < CccGroupWriter
  GROUP = "cragmontclimbingclub@cragmontclimbingclub.org"
  MEMBERS_PATH = "/admin/directory/v1/groups/#{GROUP}/members"
end
