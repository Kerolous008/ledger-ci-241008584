#!/usr/bin/env bash
set -uo pipefail

failures=0

check_structure() {
  echo "=== Phase 1: Structure Check ==="
  local required_dirs=("batches" "scripts" "tests/sample_batches")
  local di

  for dir in "${required_dirs[@]}"; do
    if [[ -d "$dir" ]]; then
      echo "[PASS] Directory exists: $dir"
    else
      echo "[FAIL] Missing required directory: $dir" >&2
      ((failures++))
    fi
  done

  if [[ -f "tests/expected_output.txt" ]]; then
    echo "[PASS] File exists: tests/expected_output.txt"
  else
    echo "[FAIL] Missing required file: tests/expected_output.txt" >&2
    ((failures++))
  fi
}

check_scripts() {
  echo "=== Phase 2: Script Hygiene & Syntax Check ==="
  local script first_line
  shopt -s nullglob
  local scripts=(scripts/*.sh)
  shopt -u nullglob

  if (( ${#scripts[@]} == 0 )); then
    echo "[FAIL] No .sh scripts found in scripts/" >&2
    ((failures++))
    return
  fi

  for script in "${scripts[@]}"; do
    first_line="$(head -n 1 "$script")"
    first_line="${first_line%$'\r'}"
    if [[ "$first_line" == "#!/usr/bin/env bash" || "$first_line" == "#!/bin/bash" ]]; then
      echo "[PASS] Valid shebang in $script"
    else
      echo "[FAIL] Invalid or missing shebang in $script: '$first_line'" >&2
      ((failures++))
    fi

    if [[ -x "$script" ]]; then
      echo "[PASS] Executable permission set: $script"
    else
      echo "[FAIL] Script is not executable: $script" >&2
      ((failures++))
    fi

    if bash -n "$script"; then
      echo "[PASS] Syntax OK: $script"
    else
      echo "[FAIL] Syntax error in $script" >&2
      ((failures++))
    fi
  done
}

check_secrets() {
  echo "=== Phase 3: Secret Scan ==="
  local matches
  if matches="$(grep -rnE --exclude="check_ledger.sh" "(CARD_NUMBER=|CVV=|SECRET_KEY=)" batches/ scripts/ 2>/dev/null)"; then
    echo "[FAIL] Potential secret leak detected:" >&2
    echo "$matches" >&2
    ((failures++))
  else
    echo "[PASS] No hardcoded secrets found in batches/ or scripts/"
  fi
}

check_batches() {
  echo "=== Phase 4: CSV Schema Validation ==="
  local csv_file line_num tx_id category status amount extra
  shopt -s nullglob
  local csv_files=(batches/*.csv)
  shopt -u nullglob

  if (( ${#csv_files[@]} == 0 )); then
    echo "[FAIL] No CSV files found in batches/" >&2
    ((failures++))
    return
  fi

  for csv_file in "${csv_files[@]}"; do
    if [[ ! -s "$csv_file" ]]; then
      echo "[FAIL] Empty CSV file: $csv_file" >&2
      ((failures++))
      continue
    fi

    line_num=0
    local file_ok=1
    while IFS=, read -r tx_id category status amount extra; do
      ((line_num++))
      amount="${amount%$'\r'}"
      extra="${extra%$'\r'}"

      if [[ -z "$tx_id" || -z "$category" || -n "$extra" ]]; then
        echo "[FAIL] $csv_file:$line_num - Invalid column count (expected 4)" >&2
        ((failures++))
        file_ok=0
        continue
      fi

      if [[ ! "$status" =~ ^(APPROVED|DECLINED|FLAGGED)$ ]]; then
        echo "[FAIL] $csv_file:$line_num - Invalid STATUS '$status'" >&2
        ((failures++))
        file_ok=0
      fi

      if [[ ! "$amount" =~ ^[0-9]+$ ]]; then
        echo "[FAIL] $csv_file:$line_num - Invalid AMOUNT '$amount' (must be positive integer)" >&2
        ((failures++))
        file_ok=0
      fi
    done < "$csv_file"

    if (( file_ok == 1 )); then
      echo "[PASS] Valid CSV schema: $csv_file ($line_num rows)"
    fi
  done
}

check_functional_test() {
  echo "=== Phase 5: Automated Functional Test ==="
  if diff -u <(./scripts/generate_ledger.sh tests/sample_batches) tests/expected_output.txt; then
    echo "[PASS] Functional diff test passed"
  else
    echo "[FAIL] Functional diff test failed against tests/expected_output.txt" >&2
    ((failures++))
  fi
}

check_structure
check_scripts
check_secrets
check_batches
check_functional_test

if (( failures == 0 )); then
  echo "RESULT: ALL CHECKS PASSED!"
  exit 0
else
  echo "RESULT: $failures CHECK(S) FAILED!" >&2
  exit 1
fi
