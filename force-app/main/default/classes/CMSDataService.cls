/**
 * @description Service class for making API calls to CMS data.cms.gov
 *              Handles HTTP callouts to retrieve nursing home staffing data.
 * Flow:
 *  1) Call /data.json (via Named Credential base) to locate dataset titled:
 *     "Payroll Based Journal Daily Nurse Staffing"
 *  2) Extract accessURL for the previous DISTRIBUTION_COUNT distributions
 *  3) For each distribution, call the endpoint with:
 *     filter[PROVNUM], offset=0, size={maxRecords}
 *  4) Parse and combine results into List<CMSHospitalStaffing>
 */
public with sharing class CMSDataService {

    // Named credential must point to https://data.cms.gov
    private static final String CMS_NAMED_CREDENTIAL = 'CMS_Data_API';
    private static final String TARGET_DATASET_TITLE = 'Payroll Based Journal Daily Nurse Staffing';
    private static final Integer DISTRIBUTION_COUNT = 6; // number of distributions to retrieve from the dataset
    private static final Integer DEFAULT_TIMEOUT_MS = 30000;
    private static final Integer MAX_RECORDS = 500; // set max number of records to retrieve in a single api call

    /**
     * @description Wrapper for Aggregated staffing by quarter for LWC consumption.
     */
    public class StaffingAggregate {
        @AuraEnabled public List<String> quarters;
        @AuraEnabled public List<Decimal> cna;
        @AuraEnabled public List<Decimal> lpn;
        @AuraEnabled public List<Decimal> rn;
    }
    private class AggregateTotals {
        Decimal cna = 0;
        Decimal lpn = 0;
        Decimal rn = 0;
    }

    /**
     * @description Retrieves staffing data for a specific nursing home by aggregating results
     * from the previous DISTRIBUTION_COUNT distributions of the target dataset.
     * @param providerNumber The CMS provider number (PROVNUM)
     * @return List of CMSHospitalStaffing records (combined from multiple distributions)
     */
    @AuraEnabled
    public static List<CMSHospitalStaffing> getNursingHomeStaffing(String providerNumber) {
        try {
            if (String.isBlank(providerNumber)) {
                throw new AuraHandledException('Provider number cannot be null or empty');
            }
            String catalogJson = fetchCatalog();
            List<String> accessUrls = extractAccessUrls(catalogJson, TARGET_DATASET_TITLE, DISTRIBUTION_COUNT);

            List<CMSHospitalStaffing> combined = new List<CMSHospitalStaffing>();
            for (String url : accessUrls) {
                combined.addAll(fetchDistribution(providerNumber, url, MAX_RECORDS));
            }
            return combined;

        } catch (Exception e) {
            System.debug(LoggingLevel.ERROR, 'Error calling CMS API: ' + e.getMessage() + ', Stack trace: ' + e.getStackTraceString());
            throw new AuraHandledException('Failed to retrieve nursing home staffing data: ' + e.getMessage());
        }
    }

    /**
     * @description Returns aggregated staffing hours by quarter for a provider.
     */
    @AuraEnabled(cacheable=true)
    public static StaffingAggregate getNursingHomeStaffingAggregates(String providerNumber) {
        List<CMSHospitalStaffing> rows = getNursingHomeStaffing(providerNumber);

        Map<String, AggregateTotals> byQuarter = new Map<String, AggregateTotals>();
        for (CMSHospitalStaffing r : rows) {
            if (String.isBlank(r.CY_Qtr)) continue;
            AggregateTotals t = byQuarter.get(r.CY_Qtr);
            if (t == null) {
                t = new AggregateTotals();
                byQuarter.put(r.CY_Qtr, t);
            }
            t.cna += (r.Hrs_CNA_ctr == null ? 0 : r.Hrs_CNA_ctr);
            t.lpn += (r.Hrs_LPN_ctr == null ? 0 : r.Hrs_LPN_ctr);
            t.rn  += (r.Hrs_RN_ctr  == null ? 0 : r.Hrs_RN_ctr);
        }

        StaffingAggregate out = new StaffingAggregate();
        out.quarters = new List<String>();
        out.cna = new List<Decimal>();
        out.lpn = new List<Decimal>();
        out.rn = new List<Decimal>();

        if (!byQuarter.isEmpty()) {
            List<String> quarters = new List<String>(byQuarter.keySet());
            quarters.sort();
            for (String q : quarters) {
                AggregateTotals t = byQuarter.get(q);
                out.quarters.add(q);
                out.cna.add(t.cna);
                out.lpn.add(t.lpn);
                out.rn.add(t.rn);
            }
        }
        return out;
    }

    // =========================
    // Private helper methods
    // =========================

    // Fetches the CMS data catalog JSON (/data.json) using the Named Credential base.
    private static String fetchCatalog() {
        // Request the catalog via relative path so it uses the Named Credential host
        return httpGet('data.json', DEFAULT_TIMEOUT_MS).getBody();
    }

    // Extract up to {count} accessURL values from the dataset with the given title.
    // Assumes the catalog contains a "dataset" array with entries having "title" and "distribution" items.
    private static List<String> extractAccessUrls(String catalogJson, String datasetTitle, Integer count) {
        if (String.isBlank(catalogJson)) {
            throw new AuraHandledException('Empty response received from CMS catalog');
        }

        List<String> urls = new List<String>();
        // Cast json response to map for parsing
        Map<String, Object> root = (Map<String, Object>) JSON.deserializeUntyped(catalogJson);

        // Get datasets node
        List<Object> datasets = (List<Object>) root.get('dataset');
        if (datasets == null) return urls;
    
        for (Object o : datasets) {
            Map<String, Object> ds = (Map<String, Object>) o;
    
            // Get title and check for match with target
            String dsTitle = (String) ds.get('title');
            
            if(!(dsTitle != null && dsTitle.equalsIgnoreCase(TARGET_DATASET_TITLE))) {
                // Skip if no match
                continue;
            }

            // Get distributions
            List<Object> distributions = (List<Object>) ds.get('distribution');
            if (distributions == null) continue;
            
            Integer distributionCount = 0;
            for (Object d : distributions) {
                Map<String, Object> dist = (Map<String, Object>) d;
                // Check if distribution has format key
                if(dist.containsKey('format')) {
                    if(distributionCount == 0) {
                        // Skip first distribution to avoid duplicates
                        distributionCount++;
                        continue;
                    }
                // Get and store distribution accessURL
                String distAccessUrl = (String) dist.get('accessURL');
                if (distAccessUrl != null) {
                    urls.add(distAccessUrl);
                    if (urls.size() >= count) {
                        // Stop if we have enough URLs
                        return urls;
                    }
                }
            }
        }
    }
    // return urls if any found
    return urls;
}

    // Fetch staffing list from a specific distribution accessURL with the required query params.
    private static List<CMSHospitalStaffing> fetchDistribution(String providerNumber, String accessUrl, Integer size) {
        String sep = (accessUrl != null && accessUrl.contains('?')) ? '&' : '?';
        String fullUrl = accessUrl
            + sep + 'filter[PROVNUM]=' + EncodingUtil.urlEncode(providerNumber, 'UTF-8')
            + '&offset=0'
            + '&size=' + size;

        String responseBody = httpGet(fullUrl, DEFAULT_TIMEOUT_MS).getBody();

        // Remove leading comma if present
        if (responseBody != null && responseBody.startsWith(',')) {
            responseBody = responseBody.substring(1);
        }

        return parseStaffing(responseBody);
    }

    // Generic GET method that supports both Named Credential or full URL callouts.
private static HttpResponse httpGet(String pathOrUrl, Integer timeoutMs) {
    HttpRequest request = new HttpRequest();

    String endpointToUse = null;
    String normalized = pathOrUrl != null ? pathOrUrl.trim() : '';

    // Normalize http->https
    if (!String.isBlank(normalized) && normalized.startsWithIgnoreCase('http://')) {
        normalized = 'https://' + normalized.substring(7);
    }

    // If absolute URL to our allowed host, convert to relative so it goes through the Named Credential
    if (!String.isBlank(normalized) && normalized.startsWithIgnoreCase('https://data.cms.gov')) {
        // Strip scheme and host to make it a relative path
        String rel = normalized.substring('https://data.cms.gov'.length());
        if (String.isBlank(rel)) {
            rel = '/';
        } else if (!rel.startsWith('/')) {
            rel = '/' + rel;
        }
        endpointToUse = 'callout:' + CMS_NAMED_CREDENTIAL + rel;
    } else if (!String.isBlank(normalized) && (normalized.startsWithIgnoreCase('https://') || normalized.contains('://'))) {
        // Reject other absolute hosts to avoid Remote Site dependency
        throw new AuraHandledException('Unsupported host for CMS callout. Only https://data.cms.gov is permitted.');
    } else {
        // Treat as relative path (including leading '/' or plain path)
        String rel = normalized;
        if (String.isBlank(rel)) {
            rel = '/';
        } else if (!rel.startsWith('/')) {
            rel = '/' + rel;
        }
        endpointToUse = 'callout:' + CMS_NAMED_CREDENTIAL + rel;
    }

    request.setEndpoint(endpointToUse);
    System.debug('Endpoint: ' + request.getEndpoint());
    request.setMethod('GET');
    request.setTimeout(timeoutMs != null ? timeoutMs : DEFAULT_TIMEOUT_MS);

    Http http = new Http();
    HttpResponse response = http.send(request);

    if (response.getStatusCode() != 200) {
        throw new AuraHandledException(
            'CMS API returned status code: ' + response.getStatusCode() +
            ', Body: ' + response.getBody()
        );
    }

    return response;
}

    // Deserialize JSON into staffing DTO list, returning empty list on null/empty.
    private static List<CMSHospitalStaffing> parseStaffing(String jsonBody) {
        if (String.isBlank(jsonBody)) {
            return new List<CMSHospitalStaffing>();
        }
        List<CMSHospitalStaffing> staffingData =
            (List<CMSHospitalStaffing>) JSON.deserialize(jsonBody, List<CMSHospitalStaffing>.class);
        return staffingData != null ? staffingData : new List<CMSHospitalStaffing>();
    }
}