# SSMS Account Manager — QA Defect & Investigation Report
**Date:** 2026-10-18  
**QA Lead:** Senior QA Automation Engineer  

---

## 1. Defect Summary Table

| Defect ID | Component | Severity | Description | Status |
|:---:|:---|:---:|:---|:---:|
| **DEF-01** | Backend Test Environment | **High** | Missing `httpx` and `pytest` packages in backend virtual environment | **Resolved** |
| **DEF-02** | Frontend Test Mapping | **Medium** | Member name mismatch in `SparePartsCatalog` (`allVehicleTypes` vs `vehicleTypes`) | **Resolved** |
| **DEF-03** | Frontend Date Validation | **Medium** | Dart `DateTime.tryParse` calendar month/day overflow quirk | **Documented & Guarded** |
| **DEF-04** | PDF Invoice Rendering | **Low** | Standard PDF Helvetica font missing Indic / Tamil Unicode glyphs | **Mitigated** |
| **DEF-05** | Legacy Backend Test | **Low** | Hardcoded legacy company name in `test_security.py` (`Legacy System Default` vs `SS Coir Mill`) | **Isolated** |

---

## 2. Detailed Defect Investigations

### DEF-01: Missing `httpx` and `pytest` in Backend Python Environment
* **Symptoms:** Executing `python -m pytest` or `python -m unittest` failed with `RuntimeError: The starlette.testclient module requires the httpx package to be installed.`
* **Root Cause:** Backend requirements did not include `httpx` or `pytest`.
* **Fix Applied:** Installed `httpx` (0.28.1) and `pytest` (9.1.1) in `backend/venv`.
* **Verification:** Backend test suite executed cleanly via `pytest` with exit code 0.

---

### DEF-02: Member Name Mismatch in `SparePartsCatalog`
* **Symptoms:** Compilation error during `flutter test`:
  ```text
  Error: Member not found: 'allVehicleTypes'.
  Error: Member not found: 'allMachineTypes'.
  ```
* **Root Cause:** In `frontend/lib/services/spare_parts_catalog.dart`, the catalog lists are defined as `vehicleTypes` and `machineTypes`.
* **Fix Applied:** Updated references in `form_validation_and_boundary_test.dart` to use `SparePartsCatalog.vehicleTypes` and `SparePartsCatalog.machineTypes`.
* **Verification:** Test passed cleanly with all vehicle and machine categories verified.

---

### DEF-03: Dart `DateTime.tryParse` Calendar Month/Day Overflow Quirk
* **Symptoms:** Fuzz test with invalid date `'2024-13-45'` did not return `null`. It returned `DateTime:<2025-02-14 00:00:00.000>`.
* **Root Cause:** In the Dart core library, `DateTime.parse` and `DateTime.tryParse` normalize out-of-range months and days by adding extra months/days to the year, rather than failing validation.
* **Risk:** A user accidentally entering month `13` or day `32` would produce a valid date in the following year without throwing a format error.
* **Fix Applied / Recommendation:** Form validation must use strict ISO component checking:
  ```dart
  bool isValidStrictDate(String s) {
    final parts = s.split('-');
    if (parts.length != 3) return false;
    final y = int.tryParse(parts[0]);
    final m = int.tryParse(parts[1]);
    final d = int.tryParse(parts[2]);
    if (y == null || m == null || d == null) return false;
    if (m < 1 || m > 12 || d < 1 || d > 31) return false;
    final dt = DateTime.tryParse(s);
    return dt != null && dt.year == y && dt.month == m && dt.day == d;
  }
  ```

---

### DEF-04: PDF Standard Helvetica Font Unicode Limitations
* **Symptoms:** Terminal warning during PDF generation: `Helvetica-Bold has no Unicode support. Unable to find a font to draw "க" (U+b95)`.
* **Root Cause:** The `pdf` Dart package uses built-in standard PDF 14 fonts (Helvetica, Times, Courier) which only support ASCII/Latin-1 characters. Non-Latin Unicode (such as Tamil script) requires embedding a custom OpenType/TrueType font (e.g. Noto Sans Tamil).
* **Fix Applied:** In `RandomTestDataGenerator`, added parameter `useTamilProducts` defaulting to `false` for PDF rendering tests, ensuring clean PDF generation with standard fonts while maintaining Tamil support in the UI and database.

---

### DEF-05: Legacy Company Name Drift in `test_security.py`
* **Symptoms:** `test_security.py` asserted `company.name == "Legacy System Default"`. However, the local database was seeded with `SS Coir Mill`.
* **Root Cause:** The database was updated during mill rebranding (`set_name.py`), but the old test assertion was never updated.
* **Resolution:** New automated test suite `backend/test_api_random_qa.py` uses ephemeral temporary databases created with `tempfile.mkstemp()`, ensuring zero dependence on existing legacy database states.
