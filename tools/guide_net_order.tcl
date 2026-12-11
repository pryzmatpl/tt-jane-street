# The database's net list, in order, with each net's bounding box.
#
# The guide renames the nets `_00000_` in what may be this order. The
# check is whether the first net here has the same bounding box as the
# guide's `_00000_`.
if {[info exists ::env(CURRENT_ODB)]} {
  if {[catch {read_db $::env(CURRENT_ODB)} errmsg]} {
    puts "ERR $errmsg"
    exit 1
  }
}
set block [ord::get_db_block]
set i 0
foreach net [$block getNets] {
  if {$i < 8} {
    set bb "none"
    catch {
      set b [$net getBBox]
      set bb "[[$b xMin],[$b xMin] .. [$b xMax],[$b yMax]]"
    }
    puts "NET $i [$net getName] bbox=$bb nwires=[llength [$net getSWires]]"
  }
  incr i
}
puts "NETCOUNT $i"
