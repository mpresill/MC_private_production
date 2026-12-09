# 2023_v12_VBS: private VBS semileptonic production for 2023 (NanoAODv12)

**The same 10 samples and the same condor scheme as `../2024_VBS`, using the 2023
central-production chain, in two eras: `23preBPix` (Run3Summer23) and `23postBPix`
(Run3Summer23BPix).** Each era is a separate campaign with its own seeds and its own
output folder on FNAL EOS:

    /eos/uscms/store/group/lnujj/VVJJ_Private_Production_2023_preBPix/<sample>/nanoaod_<index>.root
    /eos/uscms/store/group/lnujj/VVJJ_Private_Production_2023_postBPix/<sample>/nanoaod_<index>.root

The chain itself (McM requests, conditions, pileup library, HLT menu) comes from Weijie's
setup in `/afs/cern.ch/work/j/jinw/public/gen_VBS/{23preBPix,23postBPix}` and
`gen_VBS/tools2023/README.md`. This folder started from Weijie's raw cmsDriver configs
(`<era>/cfg_raw/`) and adds the same seed and event-ID handling as `2024_VBS`.

## Quick start

```bash
voms-proxy-init --voms cms --valid 192:00 -out $HOME/.proxy

# one test job per era first (1000 events, ~6 h, full log archived to <outdir>/logs/)
cd 23preBPix/ssWWunpolarized
condor_submit outdir=/eos/uscms/store/group/lnujj/VVJJ_Private_Production_2023_preBPix_test/ssWWunpolarized test.jdl

# the whole era
cd ../..
./submitter.sh --era 23preBPix --dry-run
./submitter.sh --era 23preBPix

# later: re-run only the jobs whose nanoaod_<index>.root is missing
./submitter.sh --era 23preBPix --resubmit --dry-run
```

`submitter.sh` works exactly like the 2024 one (same options, same pre-flight checks,
same `submitted_<stamp>.txt` record, written to `<era>/`). The only new option is
`--era`, which is required.

## The chain

| | 23preBPix | 23postBPix |
|---|---|---|
| McM campaign | Run3Summer23 | Run3Summer23BPix |
| release | CMSSW_13_0_24 (el8_amd64_gcc11), **every step** | same |
| conditions | `130X_mcRun3_2023_realistic_v15` | `130X_mcRun3_2023_realistic_postBPix_v6` |
| pileup (premix) | `Run3Summer21PrePremix-Summer23_130X_mcRun3_2023_realistic_v13-v1` | `Run3Summer21PrePremix-Summer23BPix_130X_mcRun3_2023_realistic_postBPix_v1-v1` |
| era, beamspot | `Run3_2023`, `Realistic25ns13p6TeVEarly2023Collision` | same |
| HLT menu | `2023v12` | same |
| MiniAOD / NanoAOD | MiniAODv4 / NanoAODv12 | same |
| seed offset | 300000 | 400000 |

The steps are the same five as in 2024: LHE,GEN,SIM → DIGI..HLT with premix →
RECO → PAT → NANO. The NANO step writes a **flat NanoAOD** (`NanoAODOutputModule`), as in
2024. Central production writes the EDM flavour instead (`NANOEDMAODSIM`).

The generator fragment (Pythia8 CP5, dipole recoil, PS weights) is already expanded
inside `lhe-gen-sim.py`, so the jobs need only a plain CMSSW_13_0_24 area:
`common/CMSSW_13_0_24.tar.gz` is `scram p CMSSW CMSSW_13_0_24` with nothing added.

## Layout

```
common/CMSSW_13_0_24.tar.gz       the release area, both eras
submitter.sh                      campaign submitter (--era required)
<era>/common/                     configs shared by the 10 samples of an era:
    gen-sim_to_premixraw.py           DIGI,DATAMIX,L1,DIGI2RAW,HLT (premix file list inside, ~6 MB)
    premixraw_to_aod.py               RAW2DIGI,L1Reco,RECO,RECOSIM
    aod_to_miniaod.py                 PAT
    miniaod_to_nanoaod.py             NANO
<era>/<sample>/
    lhe-gen-sim.py                    LHE,GEN,SIM; the only per-sample config (it holds the gridpack)
    run.sh run.jdl test.jdl submit.sh same as 2024_VBS, adapted to one release
```

The gridpacks are the same files as in 2024, read from
`root://cmseos.fnal.gov//store/group/lnujj/VVJJ_Private_Production_2024/gridpacks/`.
`run.sh` downloads the gridpack into the job before the chain starts.

## Seeds and event IDs (the 2024 fixes, already in)

- **Every random engine is seeded per job.** Pythia, Geant4, vertex smearing, pileup
  mixing, digitisation and reco each get a seed derived from the job seed and from the
  sample, step and engine names. cmsDriver leaves them at fixed defaults, which would
  repeat the same random sequences in every job. The MadGraph seed is the job seed itself.
- **Job seed = 1 + job index + offset.** The offset is 300000 for preBPix and 400000 for
  postBPix (`SEEDOFFSET` default in `run.sh`). These gridpacks have already been used with
  2000 (Weijie 22EE), 100000 (2024_VBS) and 230000 / 240000 (Weijie's own 2023 setup).
  **Anyone else running these samples must use an offset that doesn't overlap those
  ranges**, or they will regenerate the same events.
- **Unique (run, lumi, event).** Run is 1; each job gets its own block of lumi sections
  (5 events each) and event numbers, starting from its seed. No two jobs, and no two
  eras, share an event ID.
- **Retries keep their index.** `--resubmit` re-queues the missing indices with the same
  seeds, so a retry replaces its own output and never duplicates another job.

## Handing a sample to a colleague

Same rule as 2024: the original owner `condor_rm`s their cluster first, then the
colleague submits from their own checkout with the same `--era`, `--nevents` and
`--njobs`, so job *i* gets the same seed and writes the same `nanoaod_<i>.root`.
A colleague who wants to add events instead (an extension) must use a different
`SEEDOFFSET` range, see above.

## Not measured yet for 2023

Job time, memory and output size in `run.jdl` and in the submitter's estimates are the
**2024 measurements** (about 5 h per 1000-event job with 2 threads, 6 GB requested,
about 6 MB per 1000-event NanoAOD). The 2023 chain runs an older release with a
different HLT menu, so check the test job before submitting an era:
wall time and peak memory are in the archived log under `<outdir>/logs/`.
