#!/bin/sh
# many.sh <from> <to>: that many seeds, 12 at a time
cd /tmp/claude-0/s/667672913870/scratchpad/work/harness/out; rm -f s*.log
seq $1 $2 | xargs -P 12 -I{} sh -c 'timeout 280 ./stress {} > s{}.log 2>&1; r=$?; [ $r = 0 ] || echo "seed {} exit $r"'
cat s*.log | grep -c ^good; cat s*.log | grep ^good | awk '{e+=$5; l+=$7; u+=$9; m+=$11; v+=$13} END {print "ends",e,"led",l,"unclear",u,"late",m,"events",v}'
