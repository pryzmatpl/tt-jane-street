# The clock net list, and the tracks each net occupies per layer.
#
# This runs INSIDE OpenROAD, on the routed database, because that is where
# the net names, the clock net list and the routing all live together. The
# guide file renumbers the nets (`_00000_`), so it cannot answer this on
# its own.
#
# The question it answers: the design jams on Metal3 at 103.39%. The clock
# tree has 8,905 sinks and an average sink wire length of 2,116 um -- the
# clock spans the die more than twice over, and it is routed on the same
# layers as everything else. If the clock is a fifth of Metal3's demand, a
# clock tree on fewer layers would relieve it. If the clock is a fiftieth,
# the clock is not the problem and the signal nets are.

# The database is named by the environment, which is how the flow's own
# scripts read it -- `read_db $::env(CURRENT_ODB)`.
if {[info exists ::env(CURRENT_ODB)]} {
  if {[catch {read_db $::env(CURRENT_ODB)} errmsg]} {
    puts "ERR could not read $::env(CURRENT_ODB): $errmsg"
    exit 1
  }
}

set block [ord::get_db_block]
if {$block eq "NULL"} {
  puts "ERR no block"
  exit 1
}

# The routing layers.
#
# The LAYERS hang off the TECH, which the database owns -- `getLayers` is
# not a block method and not a database method, and calling it on either
# gives a list of the methods that ARE, which is how this was found.
set db [ord::get_db]
set tech [$db getTech]
array set layer_index {}
array set layer_pitch {}
set idx 0
foreach layer [$tech getLayers] {
  if {[$layer getRoutingLevel] > 0} {
    set layer_index([$layer getName]) $idx
    set layer_pitch([$layer getName]) [$layer getPitch]
    incr idx
  }
}
puts "LAYERS $idx"
foreach name [array names layer_index] {
  puts "LAYERDEF $name pitch=$layer_pitch($name)"
}

# The clock nets, by name.
#
# The clock net list lives on the BLOCK, not on the net: a net does not
# have `getClockNets`. And in this database the block's own list is EMPTY,
# because the step that wrote it does not carry the clock's propagation
# state.
#
# So the nets are identified by name. OpenROAD names the clock's own nets
# after the clock: the root is "clk", and the generated ones are
# "clkbuf_<level>_<index>_clk". The flow's CTS step wrote 2,263 of them.
#
# The names are read from a file the caller provides, because the ODB's
# names and the netlist's names are the same strings and matching them by
# pattern alone would miss the ones that do not look like clock nets.
if {[info exists ::env(CLOCK_NET_FILE)] && [file exists $::env(CLOCK_NET_FILE)]} {
  set fh [open $::env(CLOCK_NET_FILE) r]
  set clock_names [split [string trim [read $fh]] "\n"]
  close $fh
} else {
  set clock_names {}
}
puts "CLOCKFILE [llength $clock_names]"

array set is_clock {}
foreach name $clock_names {
  set name [string trim $name]
  if {$name ne ""} {
    set is_clock($name) 1
  }
}
set clock_count 0
foreach net [$block getNets] {
  if {[info exists is_clock([$net getName])]} {
    incr clock_count
  }
}
puts "CLOCKNETS $clock_count"

# The demand: for each net, the number of tracks it uses on each layer.
#
# A net's tracks come from its ROUTED wires. Each wire is on one layer and
# covers a span of that layer's grid, and the length of that span divided
# by the layer's pitch is what it occupies.
array set demand {}
array set clock_demand {}
set total_nets 0
set seg_count 0

foreach net [$block getNets] {
  set name [$net getName]
  incr total_nets
  set clock [expr {[info exists is_clock($name)] ? 1 : 0}]
  foreach wire [$net getSWires] {
    foreach seg [$wire getWires] {
      incr seg_count
      # The segment's layer is `getTechLayer` -- a TECHNICAL layer, whose
      # name is the PDK's ("Metal3"), not a routing layer's index.
      set lname ""
      catch { set lname [[$seg getTechLayer] getName] }
      if {$lname eq "" || ![info exists layer_index($lname)]} continue
      # The length of the segment.
      #
      # `getLength` returns 0 here -- it is not the segment's length. The
      # segment's extent comes from its bounding box, so the box is what
      # is measured.
      set wlen 0.0
      catch {
        set bb [$seg getBBox]
        set dx [expr {abs([$bb xMax] - [$bb xMin])}]
        set dy [expr {abs([$bb yMax] - [$bb yMin])}]
        set wlen [expr {$dx > $dy ? $dx : $dy}]
      }
      if {$wlen <= 0} continue
      # The length is in DATABASE UNITS and the pitch is too, so the
      # quotient is the number of tracks the segment occupies.
      set pitch $layer_pitch($lname)
      if {$pitch <= 0} continue
      set tracks [expr {$wlen / $pitch}]
      set li $layer_index($lname)
      incr demand($li) $tracks
      if {$clock} {
        incr clock_demand($li) $tracks
      }
    }
  }
}
puts "NETS $total_nets SEGMENTS $seg_count"

set i 0
foreach layer [$tech getLayers] {
  if {[$layer getRoutingLevel] <= 0} continue
  set lname [$layer getName]
  set d [expr {[info exists demand($i)] ? $demand($i) : 0}]
  set c [expr {[info exists clock_demand($i)] ? $clock_demand($i) : 0}]
  set s [expr {$d - $c}]
  puts "LAYER $lname total=[format %.0f $d] clock=[format %.0f $c] signal=[format %.0f $s] clock_share=[format %.2f [expr {$d > 0 ? 100.0*$c/$d : 0.0}]]"
  incr i
}
