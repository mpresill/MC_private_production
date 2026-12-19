# 2022_postEE_VBS: private VBS semileptonic production for 2022 postEE (NanoAODv12)

**The same 10 samples and the same condor scheme as `../2024_VBS` and `../2023_v12_VBS`,
using the 2022 postEE (Run3Summer22EE) chain.** Outputs go to FNAL EOS:

    /eos/uscms/store/group/lnujj/VVJJ_Private_Production_2022_postEE/<sample>/nanoaod_<index>.root

The chain comes from Weijie's setup in `/afs/cern.ch/work/j/jinw/public/gen_VBS/22EE`
(the `ssWWunpolarized` configs, which are shared by every sample apart from the gridpack).
This folder adds the seed and event-ID handling of `2024_VBS`, which the 22EE configs lack.

## Quick start

```bash
voms-proxy-init --voms cms --valid 192:00 -out $HOME/.proxy

# one test job first (1000 events, ~6 h, full log archived to <outdir>/logs/)
cd ssWWunpolarized
condor_submit outdir=/eos/uscms/store/group/lnujj/VVJJ_Private_Production_2022_postEE_test/ssWWunpolarized test.jdl

# the whole campaign, or a subset with --samples "a b c"
cd ..
./submitter.sh --dry-run
./submitter.sh

# later: re-run only the jobs whose nanoaod_<index>.root is missing
./submitter.sh --resubmit --dry-run
```

`submitter.sh` works exactly like the 2024 and 2023 ones (same options, same pre-flight
checks, same `submitted_<stamp>.txt` record). There is no `--era`: this folder is one era.

## The chain

| | |
|---|---|
| McM campaign | Run3Summer22EE |
| releases | CMSSW_12_4_19 (LHE,GEN,SIM), CMSSW_12_4_16 (DIGI-premix-HLT, RECO), both `el8_amd64_gcc10`; CMSSW_13_0_13 (MiniAODv4, NanoAODv12), `el8_amd64_gcc11` |
| conditions | `124X_mcRun3_2022_realistic_postEE_v1` (GEN to RECO), `130X_mcRun3_2022_realistic_postEE_v6` (MINI, NANO) |
| pileup (premix) | `/Neutrino_E-10_gun/Run3Summer21PrePremix-Summer22_124X_mcRun3_2022_realistic_v11-v2/PREMIX` |
| era, beamspot | `Run3` (MINI: `Run3,run3_miniAOD_12X`), `Realistic25ns13p6TeVEarly2022Collision` |
| HLT menu | `2022v14` |
| NanoAOD | v12, **flat** (`NanoAODOutputModule`) |
| seed offset | 500000 |

The releases are the ones Weijie's 22EE jobs use. The three tarballs in `common/` are plain
`scram p CMSSW <release>` areas with nothing added: the generator fragment is already
expanded inside `lhe-gen-sim.py`. Weijie's CMSSW_13_0_13 area has a recompiled
`PhysicsTools/NanoAOD`, but the only change is a debug-print switch in
`GenWeightsTableProducer.cc`, so the plain release gives the same output.

## Layout

```
common/                           shared by all 10 samples:
    CMSSW_12_4_19.tar.gz CMSSW_12_4_16.tar.gz CMSSW_13_0_13.tar.gz
    gen-sim_to_premixraw.py           DIGI,DATAMIX,L1,DIGI2RAW,HLT (premix file list inside, ~5 MB)
    premixraw_to_aod.py               RAW2DIGI,L1Reco,RECO,RECOSIM
    aod_to_miniaod.py                 PAT
    miniaod_to_nanoaod.py             NANO
submitter.sh                      campaign submitter
<sample>/
    lhe-gen-sim.py                    LHE,GEN,SIM; the only per-sample config (it holds the gridpack)
    run.sh run.jdl test.jdl submit.sh same as 2023_v12_VBS, adapted to three releases
```

The gridpacks are the same files as in 2024 and 2023, read from
`root://cmseos.fnal.gov//store/group/lnujj/VVJJ_Private_Production_2024/gridpacks/`
(ssWW uses the decay-chain `_DC_` gridpacks). `run.sh` downloads the gridpack into the job.

## What was wrong in the 22EE configs, and what changed

| 22EE configs | here |
|---|---|
| only the gridpack seed is per job (`2000 + index`); the pileup-mixing and RECO steps receive no seed at all, and Pythia, Geant4 and the other engines keep fixed defaults | every random engine of the three seeded steps gets a seed from the job seed and the sample, step and engine names |
| every file is run 1, lumi 1, events 1..N (`numberEventsInLuminosityBlock = nEvents`) | each job has its own block of lumi sections (5 events each) and event numbers |
| job *i* of every sample gets the same seed | the sample name is part of every engine's seed (the MadGraph seed is the job seed itself, on a different gridpack per sample) |
| the configs run with a default seed if none is given | the configs refuse to run without `randomSeed` and `sample` |

Weijie's 22EE outputs were checked event by event earlier: the physics content is
independent between jobs (each job starts from different LHE events), but the event IDs
repeat in every file.

## Seeds and event IDs

- **Job seed = 1 + job index + 500000** (`SEEDOFFSET` default in `run.sh`). Offsets already
  used with these gridpacks: 2000 (Weijie 22EE), 100000 (2024_VBS), 230000 / 240000
  (Weijie's 2023 setup), 300000 / 400000 (2023_v12_VBS). **Anyone else running these
  samples must use an offset that doesn't overlap those ranges.**
- **Retries keep their index.** `--resubmit` re-queues the missing indices with the same
  seeds, so a retry replaces its own output and never duplicates another job.
- **Each sample has exactly one owner.** Two people submitting the same sample would
  generate identical events. To hand a sample over, the owner `condor_rm`s their cluster
  first, then the colleague submits with the same `--nevents` and `--njobs`.

## Wall time

The osWW EWK samples (`osWWunpolarized_Wptojj_Wmtolv`, `osWWunpolarized_Wptolv_Wmtojj`)
have a much slower generation step than the others. In 2023 preBPix about half of their
jobs vanished without a log, most likely killed at the 24 h limit. Their `run.jdl`
therefore defaults to `+JobFlavour = "testmatch"` (3 days); the other samples keep
`tomorrow`.

## Measured on condor (2022 ssWW, December 2026)

Two `run.jdl` jobs of 1000 events with 2 threads (cluster 9944848):

| | job 0 | job 1 | requested in `run.jdl` |
|---|---|---|---|
| wall time | 8h20m | 7h35m | 24 h (`tomorrow`) |
| of which LHE,GEN,SIM | 5h29m | 4h53m | |
| peak memory | 3758 MB | 3080 MB | 6000 MB |
| disk | 4.1 GB | 4.1 GB | 6 GB |
| NanoAOD | 5.0 MB | 5.0 MB | |

That is about 29 s/event, slower than 2024 (23 s/event), but far inside the limits. The
osWW EWK samples were not measured; they keep `testmatch`. Both NanoAODs were checked:
1000 events each, event IDs in each job's own range, no NaN, 9 scale / 103 PDF / 4 PS
weights, and no shared event IDs, LHE events, gen jets or reco jets between the jobs.
