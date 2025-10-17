#!/usr/bin/env node
/**
 * Transform CMS nursing home provider CSV into two Account import CSVs under a total cap.
 *
 * This script DOES NOT modify the original transform_cms_accounts.js. It provides a capped alternative.
 *
 * Outputs:
 * - data/Accounts_Chains_Capped.csv     (parents)  columns: Name,ChainExternalId__c,Type
 * - data/Accounts_Facilities_Capped.csv (children) columns: ProviderNumber__c,Name,BillingStreet,BillingCity,BillingState,BillingPostalCode,Phone,Parent.ChainExternalId__c,Type
 *
 * Source CSV expected headers (at minimum):
 * ProviderNumber__c,Name,BillingStreet,BillingCity,BillingState,BillingPostalCode,Phone,Chain Name,Chain ID
 *
 * Rules:
 * - Total Accounts created by these outputs must be <= MAX_ACCOUNTS (default 5000). Override via env: MAX_ACCOUNTS=5000
 * - If a chain is included, ALL of its child facilities must be included.
 * - Standalone facilities (no Chain ID) may be included to fill remaining capacity.
 * - Type is set to "Chain" or "Facility".
 * - ProviderNumber__c is zero-padded to 6 characters.
 * - Parent.ChainExternalId__c is set from "Chain ID" (blank if independent facility).
 */

const fs = require('fs');
const path = require('path');

const INPUT_DEFAULT = path.join('data', 'NH_ProviderInfo_Sep2025.csv');
const OUT_CHAINS = path.join('data', 'Accounts_Chains_Capped.csv');
const OUT_FACILITIES = path.join('data', 'Accounts_Facilities_Capped.csv');
const MAX_TOTAL = Number.isFinite(parseInt(process.env.MAX_ACCOUNTS, 10))
  ? parseInt(process.env.MAX_ACCOUNTS, 10)
  : 5000;

function readText(filePath) {
  return fs.readFileSync(filePath, 'utf8');
}

// Basic CSV parser that supports quoted fields with commas and double-quote escaping
function parseCsv(text) {
  // Normalize line endings
  const s = text.replace(/\r\n/g, '\n').replace(/\r/g, '\n');
  const rows = [];
  let row = [];
  let field = '';
  let inQuotes = false;

  for (let i = 0; i < s.length; i++) {
    const c = s[i];

    if (inQuotes) {
      if (c === '"') {
        const next = s[i + 1];
        if (next === '"') {
          // Escaped quote
          field += '"';
          i++;
        } else {
          // End of quoted field
          inQuotes = false;
        }
      } else {
        field += c;
      }
    } else {
      if (c === '"') {
        inQuotes = true;
      } else if (c === ',') {
        row.push(field);
        field = '';
      } else if (c === '\n') {
        row.push(field);
        rows.push(row);
        row = [];
        field = '';
      } else {
        field += c;
      }
    }
  }
  // Last field/row (if file doesn't end with newline)
  if (field.length > 0 || inQuotes || row.length > 0) {
    row.push(field);
    rows.push(row);
  }
  return rows;
}

function csvLine(fields) {
  return fields
    .map((v) => {
      if (v === null || v === undefined) return '';
      const s = String(v);
      if (/[",\n]/.test(s)) {
        return '"' + s.replace(/"/g, '""') + '"';
      }
      return s;
    })
    .join(',');
}

function writeCsv(filePath, header, rows) {
  const dir = path.dirname(filePath);
  if (!fs.existsSync(dir)) {
    fs.mkdirSync(dir, { recursive: true });
  }
  const lines = [csvLine(header), ...rows.map((r) => csvLine(r))];
  fs.writeFileSync(filePath, lines.join('\n'));
}

function padProvNum(val) {
  if (val == null) return '';
  let s = String(val).trim();
  if (s === '') return '';
  // Strip any non-digits defensively
  s = s.replace(/\D/g, '');
  if (s.length === 0) return '';
  if (s.length < 6) {
    s = s.padStart(6, '0');
  }
  return s;
}

function main() {
  const inputPath = process.argv[2] ? process.argv[2] : INPUT_DEFAULT;
  if (!fs.existsSync(inputPath)) {
    console.error(`Input file not found: ${inputPath}`);
    process.exit(1);
  }

  const raw = readText(inputPath);
  // Remove BOM if present
  const text = raw.charCodeAt(0) === 0xfeff ? raw.slice(1) : raw;

  const rows = parseCsv(text);
  if (rows.length === 0) {
    console.error('Input CSV is empty.');
    process.exit(1);
  }

  // Build header index map (case-sensitive to match expected names)
  const header = rows[0].map((h) => (h || '').trim());
  const colIdx = {};
  header.forEach((h, i) => (colIdx[h] = i));

  const requiredCols = [
    'ProviderNumber__c',
    'Name',
    'BillingStreet',
    'BillingCity',
    'BillingState',
    'BillingPostalCode',
    'Phone',
    'Chain Name',
    'Chain ID',
    'BillingLongitude',
    'BillingLatitude',
  ];
  const missing = requiredCols.filter((c) => !(c in colIdx));
  if (missing.length) {
    console.error(`Missing required column(s): ${missing.join(', ')}`);
    process.exit(1);
  }

  const chainsHeader = ['Name', 'ChainExternalId__c', 'Type'];
  const facilitiesHeader = [
    'ProviderNumber__c',
    'Name',
    'BillingStreet',
    'BillingCity',
    'BillingState',
    'BillingPostalCode',
    'Phone',
    'Parent.ChainExternalId__c',
    'Type',
    'BillingLongitude',
    'BillingLatitude',
  ];

  // Build groups: chainId -> { name, facilities: [facilityRowArrays] }
  const chainsMap = new Map();
  // Standalone facilities (no chain)
  const standaloneFacilities = [];

  for (let r = 1; r < rows.length; r++) {
    const row = rows[r];
    if (!row || row.length === 0) continue;

    const prov = row[colIdx['ProviderNumber__c']] || '';
    const provPadded = padProvNum(prov);
    // Skip facilities with no provider number
    if (!provPadded) continue;

    const name = row[colIdx['Name']] || '';
    const street = row[colIdx['BillingStreet']] || '';
    const city = row[colIdx['BillingCity']] || '';
    const state = row[colIdx['BillingState']] || '';
    const postal = row[colIdx['BillingPostalCode']] || '';
    const phone = row[colIdx['Phone']] || '';
    const chainName = (row[colIdx['Chain Name']] || '').trim();
    const chainIdRaw = (row[colIdx['Chain ID']] || '').trim();
    const long = (row[colIdx['BillingLongitude']] || '').trim();
    const lat = (row[colIdx['BillingLatitude']] || '').trim();

    const facilityRow = [
      provPadded,
      name,
      street,
      city,
      state,
      postal,
      phone,
      chainIdRaw || '',
      'Facility',
      long,
      lat,
    ];

    if (chainIdRaw) {
      if (!chainsMap.has(chainIdRaw)) {
        chainsMap.set(chainIdRaw, { name: chainName || '', facilities: [facilityRow] });
      } else {
        const group = chainsMap.get(chainIdRaw);
        group.facilities.push(facilityRow);
        if (!group.name && chainName) {
          group.name = chainName;
        }
      }
    } else {
      standaloneFacilities.push(facilityRow);
    }
  }

  // Selection under MAX_TOTAL cap
  // Strategy: include smallest chains first (1 parent + N children), then fill remaining capacity with standalone facilities.
  const chainGroups = [];
  for (const [cid, group] of chainsMap.entries()) {
    chainGroups.push({
      cid,
      name: group.name,
      size: 1 + group.facilities.length, // 1 parent + facilities
      facilities: group.facilities,
    });
  }
  chainGroups.sort((a, b) => a.size - b.size);

  const chainRows = [];
  const facilityRows = [];
  let totalAccounts = 0;
  let includedChains = 0;
  let includedChainFacilities = 0;

  for (const g of chainGroups) {
    if (totalAccounts + g.size > MAX_TOTAL) {
      break;
    }
    const finalName = g.name || `Chain ${g.cid}`;
    chainRows.push([finalName, g.cid, 'Chain']);
    facilityRows.push(...g.facilities);
    totalAccounts += g.size;
    includedChains += 1;
    includedChainFacilities += g.facilities.length;
  }

  // Fill remaining capacity with standalone facilities
  let includedStandalone = 0;
  for (let i = 0; i < standaloneFacilities.length && totalAccounts < MAX_TOTAL; i++) {
    facilityRows.push(standaloneFacilities[i]);
    totalAccounts += 1; // only facility (no parent)
    includedStandalone += 1;
  }

  // Write outputs
  writeCsv(OUT_CHAINS, chainsHeader, chainRows);
  writeCsv(OUT_FACILITIES, facilitiesHeader, facilityRows);

  console.log('Capped transformation complete:');
  console.log(`- MAX_ACCOUNTS: ${MAX_TOTAL}`);
  console.log(`- Included Chains: ${includedChains}`);
  console.log(`- Facilities from included Chains: ${includedChainFacilities}`);
  console.log(`- Standalone Facilities included: ${includedStandalone}`);
  console.log(`- Total Accounts (chains + facilities): ${totalAccounts}`);
  console.log(`Outputs:`);
  console.log(`- Chains CSV:     ${OUT_CHAINS} (${chainRows.length} rows)`);
  console.log(`- Facilities CSV: ${OUT_FACILITIES} (${facilityRows.length} rows)`);
}

if (require.main === module) {
  try {
    main();
  } catch (e) {
    console.error(e && e.stack ? e.stack : e);
    process.exit(1);
  }
}
