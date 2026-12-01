# MADIVA Gen3 Metadata ETL & Ingestion Runbook

This document covers the end-to-end pipeline for extracting, cleaning, anonymising, and submitting patient metadata from the `madiva` PostgreSQL database to Gen3 Sheepdog.

> **Scope & Access:** This runbook covers structured clinical and socioeconomic metadata only. For bulk genomic/microbiome files (`.fastq.gz`, `.bam`), see `Data_file_uploads.md`. The source `madiva` PostgreSQL database is strictly access-controlled; ensure you have explicit authorization before extracting raw tables.

**Core Scripts (Wits HPC):** `build_mappings.py`, `all_cleanup.py`, `data_upload.py`, `submit_etl.sh`

---

## 1. Pipeline Architecture

```text
schema.json ────────────────────────► build_mappings.py ──► enum_mappings.yaml

raw/individuals_raw.tsv ────────────► process_individuals_table() ──┬──► payloads/payload_subject.tsv
                                                                    └──► payloads/payload_demographic.tsv

raw/ncdindicators_raw.tsv ──────────► process_template_nodes() ─────┬──► payloads/payload_ncd_vital.tsv
  (driven by templates/*.json)                                      ├──► payloads/payload_ncd_lab.tsv
                                                                    ├──► payloads/payload_medical_history.tsv
                                                                    └──► payloads/payload_ncd_lifestyle.tsv

raw/individualsesindicators_raw.tsv ► process_template_nodes() ────────► payloads/payload_socioeconomic.tsv
```

---

## 2. Transformation Logic
This logic is driven by the specifications set out in the data dictionary as well as typical Gen3 conformities.

### A. Schema-Driven Enum Mapping (`build_mappings.py`)
Instead of hardcoding enum translations, `build_mappings.py` crawls `schema.json` (including nested `anyOf`/`oneOf` blocks) to generate `enum_mappings.yaml`:
* Extracts leading numeric codes from Gen3 string enums (e.g., mapping `333` → `"333-don't know"`).
* Applies global sentinel repair before node-specific mapping, converting HDSS negative codes (`-111`, `-222`, `-333`, `-444`, `-777`, `-888`, `-999`) to their positive Gen3 equivalents (defaulting unmapped/missing values to `"999-missing"`).

### B. Core Cleaning & Valid ID Intersection (`all_cleanup.py`)
Before any node payload is built, every raw table passes through shared standardisation:
* **Whitespace Stripping:** Blank strings are converted to `NaN` so downstream `fillna()` rules apply cleanly.
* **ID Normalisation:** Float artifacts (e.g., trailing `.0`) and whitespace are stripped from `individual_id`.
* **Anonymisation:** The normalised ID is hashed with a one-way salted SHA256 function, producing a consistent 10-character `submitter_id` across runs.
* **Valid ID Intersection:** `get_valid_ids()` computes the inner-join intersection of subjects present across `individuals_raw.tsv`, `ncdindicators_raw.tsv`, and `individualsesindicators_raw.tsv` (yielding **67,463** valid subjects; see `MADIVA_Data.md` for SQL counts and QC notes). Orphaned records outside this set are dropped.

### C. Node Generation
* **Parent Table (`process_individuals_table()`):**
  * `payload_subject.tsv` — Maps `individual_id` → `submitter_id`, `hdss_name` → `projects.code` via `PROJECT_MAP` (`Agincourt`, `Nairobi`), and sets `type = 'subject'`.
  * `payload_demographic.tsv` — Links to Subject via `subjects.submitter_id = individual_id`, assigns `submitter_id = demo-{individual_id}`, and sets `type = 'demographic'`.
* **Child Template Nodes (`process_template_nodes()`):**
  * Intersects raw dataframe columns with each node's JSON schema template, applies `enum_mappings.yaml`, assigns unique IDs (`{node_name}-{individual_id}-{row_index}`), and outputs `payload_ncd_vital.tsv`, `payload_ncd_lab.tsv`, `payload_medical_history.tsv`, `payload_ncd_lifestyle.tsv`, and `payload_socioeconomic.tsv`.

---

## 3. Execution Steps 

1. **Extract Raw Data:** Export the latest raw `.tsv` tables from the `madiva` PostgreSQL database into `raw/`.
2. **Sync Data Dictionary:** Pull the latest `schema.json` and `templates/*.json` if the data dictionary has changed (see `Data_dictionary.md`).
3. **Generate Enum Mappings:**
   ```bash
   python build_mappings.py
   ```
4. **Clean & Build Payloads:**
   ```bash
   python all_cleanup.py
   ```
5. **Verify Submission Order:** Confirm `submission_order.yaml` lists parent nodes before children (`subject` must always be submitted before `demographic`, `socioeconomic`, and `ncd_*` nodes).
6. **Submit to Sheepdog:**
   * For small test batches:
     ```bash
     python data_upload.py
     ```
   * For full production runs (~2 million JSON records posted to `https://gen3-dev.core.wits.ac.za/api/`), copy the payloads via `scp` to the  cluster and submit via SLURM:
     ```bash
     sbatch submit_etl.sh
     ```
7. **Refresh Exploration Layer:** After submission completes, trigger a Tube ETL run to flatten the new PostgreSQL records into Elasticsearch, then restart `guppy` and `portal` (see `Elasticsearch_setup.md` Steps 5–6).

---

## 4. Known Limitations

* **Hardcoded Relative Paths:** Scripts assume they are executed from a working directory containing `raw/`, `templates/`, and `payloads/`.
* **Strict Project Allow-List:** `PROJECT_MAP` currently accepts only `Agincourt` and `Nairobi`. Any other `hdss_name` maps to `NaN` and will fail Sheepdog project-link validation.