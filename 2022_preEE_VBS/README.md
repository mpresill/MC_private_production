# 2022_preEE_VBS: private VBS semileptonic production for 2022 preEE (NanoAODv12)

**The same 10 samples and the same condor scheme as `../2022_postEE_VBS`, using the 2022
preEE (Run3Summer22) chain.** Outputs go to FNAL EOS:

    /eos/uscms/store/group/lnujj/VVJJ_Private_Production_2022_preEE/<sample>/nanoaod_<index>.root

The chain comes from Weijie's setup in `/afs/cern.ch/work/j/jinw/public/gen_VBS/22preEE`
(`cfg_raw/` for the cmsDriver configs, `cfg/` for his patched ones). This folder adds the
seed and event-ID handling of `2022_postEE_VBS`, which his configs only partly have.

## Quick start

```bash
voms-proxy-init --voms cms --valid 192:00 -out $HOME/.proxy
export X509_USER_PROXY=$HOME/.proxy   # the proxy condor_submit ships to the jobs

# a small test first (2 jobs of 1000 events, ~8 h, full logs archived to <outdir>/logs/)
cd ssWWunpolarized
condor_submit outdir=/eos/uscms/store/group/lnujj/VVJJ_Private_Production_2022_preEE_test/ssWWunpolarized njobs=2 keeplog=1 run.jdl

# the whole campaign, or a subset with --samples "a b c"
cd ..
./submitter.sh --dry-run
./submitter.sh

# later: re-run only the jobs whose nanoaod_<index>.root is missing
./submitter.sh --resubmit --dry-run
```

`submitter.sh` works like the 2022 postEE one (same options, same `submitted_<stamp>.txt`
record), with three changes from the PR #9 review:

- **Retries use the original job range and job size.** `--resubmit` reads each sample's
  `njobs` and `nevents` from the newest `submitted_*.txt` in this folder with the same
  output directory. With no record (the sample was submitted from another account or
  checkout), pass the original `--njobs` and `--nevents`.
- **A half-copied file never counts as done.** `run.sh` uploads to
  `nanoaod_<index>.root.part` and renames it once the copy is complete.
- **Output must be on EOS.** `submit.sh` and `submitter.sh` refuse any other path: a
  batch job would write it inside its sandbox, which is deleted when the job ends.

## The chain

| | |
|---|---|
| McM campaign | Run3Summer22 |
| releases | CMSSW_12_4_25 (LHE,GEN,SIM; DIGI-premix-HLT; RECO), `el8_amd64_gcc10`; CMSSW_13_0_24 (MiniAODv4, NanoAODv12), `el8_amd64_gcc11` |
| conditions | `124X_mcRun3_2022_realistic_v12` (GEN to RECO), `130X_mcRun3_2022_realistic_v5` (MINI, NANO) |
| pileup (premix) | `/Neutrino_E-10_gun/Run3Summer21PrePremix-Summer22_124X_mcRun3_2022_realistic_v11-v2/PREMIX` (same library as postEE) |
| era, beamspot | `Run3` (MINI: `Run3,run3_miniAOD_12X`), `Realistic25ns13p6TeVEarly2022Collision` |
| HLT menu | `2022v12` |
| NanoAOD | v12, **flat** (`NanoAODOutputModule`) |
| seed offset | 600000 |

The two tarballs in `common/` are plain `scram p CMSSW <release>` areas with nothing
added. `CMSSW_13_0_24.tar.gz` is the same file as `../2023_v12_VBS/common/`.

**The LHE,GEN,SIM configs are the postEE ones with the preEE conditions tag.** Weijie's
preEE and postEE configs differ only in the conditions: the generator (Pythia CP5, PS
weights) and the LHE producer blocks are identical. The premix and RECO configs come from
Weijie's `cfg/`, with his seed code replaced by ours. MINI and NANO are his, unchanged.

## Layout

```
common/                           shared by all 10 samples:
    CMSSW_12_4_25.tar.gz CMSSW_13_0_24.tar.gz
    gen-sim_to_premixraw.py           DIGI,DATAMIX,L1,DIGI2RAW,HLT (premix file list inside, ~5 MB)
    premixraw_to_aod.py               RAW2DIGI,L1Reco,RECO,RECOSIM
    aod_to_miniaod.py                 PAT
    miniaod_to_nanoaod.py             NANO
submitter.sh                      campaign submitter
<sample>/
    lhe-gen-sim.py                    LHE,GEN,SIM; the only per-sample config (it holds the gridpack)
    run.sh run.jdl test.jdl submit.sh same as 2022_postEE_VBS, adapted to two releases
```

The gridpacks are the same files as in 2024, 2023 and 2022 postEE, read from
`root://cmseos.fnal.gov//store/group/lnujj/VVJJ_Private_Production_2024/gridpacks/`.

## What was missing in the 22preEE configs, and what changed

Weijie's 22preEE configs already seed every engine of the LHE and premix steps per job,
unlike his 22EE ones. What was still missing:

| 22preEE configs | here |
|---|---|
| the RECO step receives no seed | every engine of the three seeded steps is seeded |
| the seed depends on the job only: job *i* of every sample overlays the same pileup events in the same order | the sample name is part of every engine's seed (the MadGraph seed is the job seed itself, on a different gridpack per sample) |
| every file is run 1, lumi 1, events 1..N | each job has its own block of lumi sections (5 events each) and event numbers |
| the configs run with seed 1 if none is given | the configs refuse to run without `randomSeed` and `sample` |
| `run.sh` writes only to CERN EOS and needs a `cmssw_areas.tgz` that is not in the folder | the `2022_postEE_VBS` job scripts, writing to FNAL EOS |

## Seeds and event IDs

- **Job seed = 1 + job index + 600000** (`SEEDOFFSET` default in `run.sh`). Offsets already
  used with these gridpacks: 2000 (Weijie 22EE), 100000 (2024_VBS), 220000 (Weijie's
  22preEE setup), 230000 / 240000 (Weijie's 2023 setup), 300000 / 400000 (2023_v12_VBS),
  500000 (2022_postEE_VBS). **Anyone else running these samples must use an offset that
  doesn't overlap those ranges.**
- **Retries keep their index.** `--resubmit` re-queues the missing indices with the same
  seeds, so a retry replaces its own output and never duplicates another job.
- **Each sample has exactly one owner.** Two people submitting the same sample would
  generate identical events.

## Known rare crashes (from the 2022 postEE production)

About 0.2% of postEE jobs crashed in the HLT part of the premix step, on busy events:
mostly an assertion in `SiPixelRecHitSoAFromLegacy.cc:244` (pixel hit overflow), once
`array::at` in the L1 muon packer `gmtStage2Raw`. These are bugs in the 12_4 releases, not
in this setup, and a same-seed retry probably hits the same event again. CMSSW_12_4_25 is
a later release of the same cycle, so the rate may differ.

## Wall time

The osWW EWK samples (`osWWunpolarized_Wptojj_Wmtolv`, `osWWunpolarized_Wptolv_Wmtojj`)
have a much slower generation step; their `run.jdl` defaults to `+JobFlavour = "testmatch"`
(3 days), the others to `tomorrow`.

## Condor test (Dec 2026)

ssWW, 2 jobs of 1000 events, 2 threads (cluster 9949527). Both jobs exited 0.

| | job 0 | job 1 | 2022 postEE test |
|---|---|---|---|
| wall time | 8h50m | 8h12m | 7h35m / 8h20m |
| peak memory | 3064 MB | 3043 MB | 3758 / 3080 MB |
| disk | 4.1 GB | 4.1 GB | 4.1 GB |
| NanoAOD | 5.1 MB | 5.1 MB | 5.0 MB |

The output passed the same checks as postEE:

- 1000 events per file, flat `Events` tree with 1840 branches.
- Event IDs as expected: job 0 has events 600000001-600001000 and lumis 120000001-120000200; job 1 follows on.
- MadGraph seeds 600001 and 600002.
- No non-finite values. Nothing is shared between the two jobs: no event IDs, LHE events, GenJets or Jets.
