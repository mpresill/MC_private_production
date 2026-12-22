# One-shot submitter for the 2022_preEE_VBS campaign: submits every sample with
# nevents x njobs = 2,000,000 events, running all the pre-flight checks first.
#
#   ./submitter.sh --dry-run    # show what would be submitted, submit nothing
#   ./submitter.sh              # submit everything (asks for confirmation)
#
# Retries are the same script with --resubmit: it lists what actually landed on
# EOS and re-queues only the job indices whose nanoaod_<index>.root is missing. The
# job range and events per job come from the original submitted_<stamp>.txt record.
#
#   ./submitter.sh --resubmit --samples "ssWWunpolarized" --dry-run
#
set -u

baseDir=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)

# ---------------------------------------------------------------- defaults ---
ERA=22preEE
BASE=/eos/uscms/store/group/lnujj/VVJJ_Private_Production_2022_preEE
SAMPLES="WZunpolarized_Wmtolv_Ztojj \
         WZunpolarized_Wmtolv_Ztojj_QCD \
         WZunpolarized_Wptolv_Ztojj \
         WZunpolarized_Wptolv_Ztojj_QCD \
         osWWunpolarized_Wptojj_Wmtolv \
         osWWunpolarized_Wptojj_Wmtolv_QCD \
         osWWunpolarized_Wptolv_Wmtojj \
         osWWunpolarized_Wptolv_Wmtojj_QCD \
         ssWWunpolarized \
         ssWWunpolarized_QCD"

NEVENTS=1000
NJOBS=2000
NTHREADS=2
NCPUS=2
LOGSAMPLE=ssWWunpolarized   # the one sample that archives every job log to EOS
JDL=run.jdl
# the proxy condor ships to the jobs (the jdl uses X509_USER_PROXY at submit time)
PROXY=
TARGET=2000000              # events per sample
FLAVOUR=                    # empty: keep the jdl default (tomorrow)
DRYRUN=0
YES=0
FORCE=0
RESUBMIT=0
NJOBS_SET=0
NEVENTS_SET=0

usage () {
  cat <<EOF
Usage: ./submitter.sh [options]

  --base DIR          base output directory
                      (default: $BASE)
                      each sample is written to <base>/<sample>
  --samples "a b c"   subset of samples (default: all 10)
  --nevents N         events per job    (default: $NEVENTS)
  --njobs N           jobs per sample   (default: $NJOBS)
  --nthreads N        cmsRun threads    (default: $NTHREADS)
  --ncpus N           CPUs requested per job (default: $NCPUS; set = --nthreads
                      when running multithreaded)
  --log-sample NAME   sample archiving every job log to EOS, or "none"
                      (default: $LOGSAMPLE)
  --jdl FILE          jdl to submit     (default: $JDL)
  --flavour NAME      JobFlavour: tomorrow (1d), testmatch (3d), nextweek (7d)
                      (default: whatever the jdl says, i.e. tomorrow)
  --resubmit          re-queue only the jobs whose nanoaod_<index>.root is
                      missing from <base>/<sample>, keeping each job's original
                      index (so its random seed and output name are unchanged).
                      njobs and nevents are taken per sample from the newest
                      submitted_*.txt record in this folder for the same output
                      dir; without one, pass the original --njobs and --nevents
  --dry-run           run all checks and print the commands, submit nothing
  --force             allow nevents x njobs != $TARGET events per sample, and
                      with --resubmit, submit even if jobs of the same sample
                      are still in the queue
  -y, --yes           do not ask for confirmation
  -h, --help          this message
EOF
}

while [ $# -gt 0 ]; do
  case "$1" in
    --base)        BASE=$2 ; shift 2 ;;
    --samples)     SAMPLES=$2 ; shift 2 ;;
    --nevents)     NEVENTS=$2 ; NEVENTS_SET=1 ; shift 2 ;;
    --njobs)       NJOBS=$2 ; NJOBS_SET=1 ; shift 2 ;;
    --nthreads)    NTHREADS=$2 ; shift 2 ;;
    --ncpus)       NCPUS=$2 ; shift 2 ;;
    --log-sample)  LOGSAMPLE=$2 ; shift 2 ;;
    --jdl)         JDL=$2 ; shift 2 ;;
    --flavour)     FLAVOUR=$2 ; shift 2 ;;
    --proxy)       PROXY=$2 ; shift 2 ;;
    --resubmit)    RESUBMIT=1 ; shift ;;
    --dry-run)     DRYRUN=1 ; shift ;;
    --force)       FORCE=1 ; shift ;;
    -y|--yes)      YES=1 ; shift ;;
    -h|--help)     usage ; exit 0 ;;
    *)             echo "Unknown option: $1" ; usage ; exit 1 ;;
  esac
done

fail () { echo "ERROR: $*" >&2 ; exit 1 ; }

eraDir=$baseDir

stamp=$(date -u +%Y%m%dT%H%M%SZ)
tmpdir=$(mktemp -d) || fail "cannot create a temporary directory"
trap 'rm -rf "$tmpdir"' EXIT

# Job indices already on EOS for a sample: nanoaod_<index>.root with a non-zero
# size, the same criterion run.sh uses to call a job successful. Returns non-zero
# if the directory cannot be listed at all, so a dead redirector or a missing
# proxy can never be mistaken for "nothing landed, resubmit everything".
# run.sh writes nanoaod_<index>.root only by renaming a complete upload, so a
# half-copied file (still named .part) is never counted.
# Same path -> redirector mapping as submit.sh and run.sh (only EOS is allowed).
redirector_of () {
  case "$1" in
    /eos/uscms/*) echo "root://cmseos.fnal.gov ${1#/eos/uscms}" ;;
    /store/*)     echo "root://cmseos.fnal.gov $1" ;;
    /eos/cms/*)   echo "root://eoscms.cern.ch $1" ;;
    /eos/*)       echo "root://eosuser.cern.ch $1" ;;
  esac
}
done_indices () {
  local redirector remoteDir raw=$tmpdir/ls.$$
  read -r redirector remoteDir <<< "$(redirector_of "$1")"
  # xrdfs ls -l: perms owner group size date time path
  xrdfs "$redirector" ls -l "$remoteDir" > "$raw" 2>/dev/null || return 1
  awk '$4 > 0 && $NF ~ /nanoaod_[0-9]+\.root$/ {
         n = $NF ; sub(/.*nanoaod_/, "", n) ; sub(/\.root$/, "", n) ; print n + 0
       }' "$raw" | sort -n -u
  rm -f "$raw"
}

# The njobs and nevents a sample was originally submitted with: the newest
# submitted_<stamp>.txt in this folder with a line for this sample and output dir.
# Prints "njobs nevents record", or nothing (and returns 1) if there is none.
orig_submission () {
  local rec
  for rec in $(printf '%s\n' "$eraDir"/submitted_*.txt | sort -r); do
    [ -f "$rec" ] || continue
    awk -v s="$1" -v o="$2" -v r="$rec" \
        '$1 == s && $7 == o && $2 ~ /^[0-9]+$/ { print $3, $4, r ; found = 1 ; exit }
         END { exit !found }' "$rec" && return 0
  done
  return 1
}

# ------------------------------------------------------------ pre-flight ---
echo "=== pre-flight checks ($ERA) ==="

# 0. the proxy: --proxy, else X509_USER_PROXY if it exists, else $HOME/.proxy. It is
#    exported below, and condor_submit ships exactly that file to the jobs
if [ -z "$PROXY" ]; then
  if [ -r "${X509_USER_PROXY:-}" ]; then
    PROXY=$X509_USER_PROXY
  else
    PROXY=$HOME/.proxy
  fi
fi

# 1. grid proxy, with enough life left to matter
[ -r "$PROXY" ] || fail "no readable proxy at $PROXY
       voms-proxy-init --voms cms --valid 192:00 -out $PROXY"
if ! voms-proxy-info -file "$PROXY" -exists -valid 24:00 > /dev/null 2>&1; then
  fail "proxy $PROXY is missing, expired, or has less than 24h left
       voms-proxy-init --voms cms --valid 192:00 -out $PROXY"
fi
proxyleft=$(voms-proxy-info -file "$PROXY" -timeleft 2>/dev/null)
echo "  proxy      : OK ($((proxyleft/3600))h left)"
export X509_USER_PROXY=$PROXY

# 1b. batch jobs can only write to EOS: any other path would be written inside the
#     job sandbox on the worker node, which condor deletes when the job ends
[ -n "$(redirector_of "$BASE")" ] || fail "--base $BASE is not on EOS (/eos/... or /store/...)"

# 2. the whole point of this script: really submitting 2M events per sample.
#    A retry takes each sample's values from its original submission instead (3b).
total=$((NEVENTS * NJOBS))
if [ "$RESUBMIT" -eq 1 ]; then
  echo "  events     : per sample, from the original submission record (see below)"
elif [ "$total" -ne "$TARGET" ]; then
  if [ "$FORCE" -eq 1 ]; then
    echo "  events     : WARNING $NEVENTS x $NJOBS = $total events/sample (target $TARGET), --force given"
  else
    fail "$NEVENTS events/job x $NJOBS jobs = $total events/sample, but the target is $TARGET.
       Adjust --nevents / --njobs, or pass --force if you really mean it."
  fi
else
  echo "  events     : OK $NEVENTS x $NJOBS = $total events/sample"
fi

# 3. the shared inputs in common/ and every sample folder are complete
for f in CMSSW_12_4_25.tar.gz CMSSW_13_0_24.tar.gz \
         gen-sim_to_premixraw.py premixraw_to_aod.py aod_to_miniaod.py miniaod_to_nanoaod.py; do
  [ -s "$baseDir/common/$f" ] || fail "common/$f is missing or empty"
done
needed="lhe-gen-sim.py run.sh submit.sh $JDL"
nsamples=0
for s in $SAMPLES; do
  [ -d "$eraDir/$s" ] || fail "no such sample directory: $eraDir/$s"
  for f in $needed; do
    [ -s "$eraDir/$s/$f" ] || fail "$s/$f is missing or empty"
  done
  for d in condor/err condor/out condor/logs; do
    [ -d "$eraDir/$s/$d" ] || mkdir -p "$eraDir/$s/$d"
  done
  # a jdl without the joblist branch (test.jdl) would run job 0 instead of the
  # missing indices, and its xrdcp -f would overwrite the existing nanoaod_0.root
  if [ "$RESUBMIT" -eq 1 ] && ! grep -q '^ *if defined joblist' "$eraDir/$s/$JDL"; then
    fail "$s/$JDL ignores joblist, so --resubmit cannot use it (use run.jdl)"
  fi
  nsamples=$((nsamples + 1))
done
echo "  inputs     : OK $nsamples sample(s) complete"

# 3b. with --resubmit, work out what is actually missing on EOS. The original
#     njobs defines the index space (0..njobs-1) and nevents the events per job, so
#     both come from the sample's submission record: the defaults could differ from
#     what was submitted, and a retry would then skip indices or change job sizes.
declare -A JOBLIST NMISS NDONE SNJOBS SNEV
for s in $SAMPLES; do SNJOBS[$s]=$NJOBS ; SNEV[$s]=$NEVENTS ; done
planned=$((NJOBS * nsamples))
plannedev=$((NEVENTS * planned))
if [ "$RESUBMIT" -eq 1 ]; then
  planned=0
  plannedev=0
  # a second cluster of the same sample would race the first one for the same
  # output files (same seeds, same names), so refuse unless the queue is clear of
  # it. A failed query must not pass as "nothing queued".
  if ! condor_q -af JobBatchName > "$tmpdir/batchnames" 2> "$tmpdir/q.err" \
     || grep -q 'Failed to fetch ads' "$tmpdir/q.err"; then
    [ "$FORCE" -eq 1 ] || fail "condor_q failed, so jobs still in the queue cannot be ruled out.
       Retry later, or pass --force if you know none of these samples is queued.
$(sed 's/^/       /' "$tmpdir/q.err")"
    echo "  queue      : WARNING condor_q failed, --force given, not checking for queued jobs"
    : > "$tmpdir/batchnames"
  fi
  for s in $SAMPLES; do
    queued=$(grep -Fxc "run $BASE/$s" "$tmpdir/batchnames")
    if [ "$queued" -gt 0 ] && [ "$FORCE" -ne 1 ]; then
      fail "$queued job(s) of $s are still in the queue. Let them finish, or
       condor_rm them, or pass --force if you know they are stuck."
    fi

    if orig=$(orig_submission "$s" "$BASE/$s"); then
      read -r onj onev rec <<< "$orig"
      [ "$NJOBS_SET" -eq 0 ] || [ "$NJOBS" -eq "$onj" ] \
        || fail "--njobs $NJOBS, but $s was submitted with njobs=$onj ($(basename "$rec"))"
      [ "$NEVENTS_SET" -eq 0 ] || [ "$NEVENTS" -eq "$onev" ] \
        || fail "--nevents $NEVENTS, but $s was submitted with nevents=$onev ($(basename "$rec"))"
      SNJOBS[$s]=$onj ; SNEV[$s]=$onev
    elif [ "$NJOBS_SET" -eq 0 ] || [ "$NEVENTS_SET" -eq 0 ]; then
      fail "no submitted_*.txt record for $s with output dir $BASE/$s in $eraDir
       (submitted from another account or checkout?). Pass the --njobs and --nevents
       it was originally submitted with."
    fi

    done_indices "$BASE/$s" > "$tmpdir/$s.done" \
      || fail "cannot list $BASE/$s - is the proxy valid and the directory there?"
    jl=$eraDir/$s/condor/resubmit_$stamp.txt
    awk -v n="${SNJOBS[$s]}" 'BEGIN { while ((getline i < ARGV[1]) > 0) have[i+0] = 1
                               for (j = 0; j < n; j++) if (!(j in have)) print j }' \
        "$tmpdir/$s.done" > "$jl"
    NDONE[$s]=$(wc -l < "$tmpdir/$s.done")
    NMISS[$s]=$(wc -l < "$jl")
    JOBLIST[$s]=condor/resubmit_$stamp.txt
    [ "${NMISS[$s]}" -gt 0 ] || rm -f "$jl"
    planned=$((planned + NMISS[$s]))
    plannedev=$((plannedev + NMISS[$s] * SNEV[$s]))
  done
  [ "$planned" -gt 0 ] || { echo "  resubmit   : nothing missing, all samples complete" ; exit 0 ; }
  echo "  resubmit   : OK $planned job(s) missing across $nsamples sample(s)"
fi

# 4. room in the queue
maxjobs=$(condor_config_val -schedd MAX_JOBS_PER_OWNER 2>/dev/null)
[[ "$maxjobs" =~ ^[0-9]+$ ]] || maxjobs=100000
if ! condor_q -totals > "$tmpdir/totals" 2> "$tmpdir/q.err" \
   || grep -q 'Failed to fetch ads' "$tmpdir/q.err"; then
  fail "condor_q -totals failed, cannot check room in the queue. Retry later.
$(sed 's/^/       /' "$tmpdir/q.err")"
fi
inqueue=$(awk -v u="$(whoami):" '$1=="Total" && $3==u {print $4; exit}' "$tmpdir/totals")
[[ "$inqueue" =~ ^[0-9]+$ ]] || inqueue=0
if [ $((inqueue + planned)) -gt "$maxjobs" ]; then
  fail "$inqueue jobs already queued + $planned planned > MAX_JOBS_PER_OWNER ($maxjobs)"
fi
echo "  queue      : OK $inqueue queued + $planned planned <= $maxjobs"

# ---------------------------------------------------------------- summary ---
echo
if [ "$RESUBMIT" -eq 1 ]; then
  printf "%-36s %9s %8s %8s %8s %12s  %s\n" SAMPLE EV/JOB JOBS DONE MISSING EVENTS DESTINATION
  for s in $SAMPLES; do
    printf "%-36s %9d %8d %8d %8d %12d  %s\n" "$s" "${SNEV[$s]}" "${SNJOBS[$s]}" \
      "${NDONE[$s]}" "${NMISS[$s]}" "$((SNEV[$s] * NMISS[$s]))" "$BASE/$s"
  done
else
  printf "%-36s %9s %8s %12s  %s\n" SAMPLE EV/JOB JOBS EVENTS DESTINATION
  for s in $SAMPLES; do
    printf "%-36s %9d %8d %12d  %s\n" "$s" "$NEVENTS" "$NJOBS" "$total" "$BASE/$s"
  done
fi
echo
echo "  threads/job    : $NTHREADS  (request_cpus = $NCPUS)"
echo "  full job logs  : $([ "$LOGSAMPLE" = none ] && echo "failures only" || echo "every job of $LOGSAMPLE (-> <outdir>/logs/), failures elsewhere")"
echo "  jdl            : $JDL"
echo "  wall-time limit: ${FLAVOUR:-tomorrow (jdl default)}"
echo "  total jobs     : $planned"
echo "  total events   : $plannedev"
echo "  est. output    : ~$(( plannedev * 51 / 10000000 )) GB   (5.1 kB/event measured, 2022 preEE ssWW)"
if [ "$NTHREADS" -ge 2 ]; then
  secperev=31 ; threadnote="2 threads"
else
  secperev=30 ; threadnote="1 thread"
fi
echo "  est. wall time : ~$(( plannedev * secperev / 3600 )) job-hours ($secperev s/event measured on the 2022 preEE chain for ssWW, $threadnote; osWW EWK is slower)"
echo

# the flavour macro is only passed when asked for, so an unset --flavour keeps
# whatever the jdl itself says
flavourarg=""
[ -n "$FLAVOUR" ] && flavourarg="flavour=$FLAVOUR"

if [ "$DRYRUN" -eq 1 ]; then
  echo "=== dry run, submitting nothing ==="
  for s in $SAMPLES; do
    keeplog=0 ; [ "$s" = "$LOGSAMPLE" ] && keeplog=1
    if [ "$RESUBMIT" -eq 1 ]; then
      [ "${NMISS[$s]}" -gt 0 ] || { echo "# $s complete, skipped" ; continue ; }
      echo "(cd $eraDir/$s && condor_submit outdir=$BASE/$s joblist=${JOBLIST[$s]} nevents=${SNEV[$s]} nthreads=$NTHREADS ncpus=$NCPUS keeplog=$keeplog $flavourarg $JDL)   # ${NMISS[$s]} job(s)"
    else
      echo "(cd $eraDir/$s && ./submit.sh $BASE/$s $JDL nevents=$NEVENTS njobs=$NJOBS nthreads=$NTHREADS ncpus=$NCPUS keeplog=$keeplog $flavourarg)"
    fi
  done
  [ "$RESUBMIT" -eq 1 ] && echo "job lists written to <sample>/condor/resubmit_$stamp.txt"
  exit 0
fi

if [ "$YES" -ne 1 ]; then
  read -r -p "Submit $planned jobs? [y/N] " answer
  case "$answer" in
    y|Y|yes|YES) ;;
    *) echo "aborted" ; exit 1 ;;
  esac
fi

# ------------------------------------------------------------- submission ---
record=$eraDir/$([ "$RESUBMIT" -eq 1 ] && echo resubmitted || echo submitted)_$stamp.txt
{
  echo "# submitted $(date -u +'%Y-%m-%d %H:%M:%S UTC') by $(whoami)"
  [ "$RESUBMIT" -eq 1 ] && echo "# retry of missing jobs, indices in <sample>/condor/resubmit_$stamp.txt"
  echo "# sample cluster njobs nevents nthreads ncpus outdir"
} > "$record"

nok=0
nbad=0
for s in $SAMPLES; do
  keeplog=0 ; [ "$s" = "$LOGSAMPLE" ] && keeplog=1
  echo "=== $s ==="
  if [ "$RESUBMIT" -eq 1 ] && [ "${NMISS[$s]}" -eq 0 ]; then
    echo "complete, skipped"
    continue
  fi
  if [ "$RESUBMIT" -eq 1 ]; then
    # straight to condor_submit: submit.sh deliberately refuses a non-empty
    # output directory, which is exactly the situation every retry is in
    njobs=${NMISS[$s]}
    out=$(cd "$eraDir/$s" && condor_submit outdir="$BASE/$s" joblist="${JOBLIST[$s]}" \
            nevents=${SNEV[$s]} nthreads=$NTHREADS ncpus=$NCPUS keeplog=$keeplog \
            $flavourarg "$JDL" 2>&1)
  else
    njobs=$NJOBS
    out=$(cd "$eraDir/$s" && ./submit.sh "$BASE/$s" "$JDL" \
            nevents=$NEVENTS njobs=$NJOBS nthreads=$NTHREADS ncpus=$NCPUS keeplog=$keeplog \
            $flavourarg 2>&1)
  fi
  echo "$out"
  cluster=$(echo "$out" | sed -n 's/.*submitted to cluster \([0-9]*\).*/\1/p' | tail -1)
  if [ -n "$cluster" ]; then
    echo "$s $cluster $njobs ${SNEV[$s]} $NTHREADS $NCPUS $BASE/$s" >> "$record"
    nok=$((nok + 1))
  else
    echo "$s FAILED - - - - $BASE/$s" >> "$record"
    nbad=$((nbad + 1))
  fi
done

echo
echo "=== $nok sample(s) submitted, $nbad failed ==="
echo "record written to $record"
echo "monitor with:  condor_q"
[ "$nbad" -eq 0 ] || exit 1
