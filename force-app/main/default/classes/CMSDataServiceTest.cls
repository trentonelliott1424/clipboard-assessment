/**
 * @description Tests for CMSDataService
 * Provides realistic multi-callout mocks that simulate:
 *  - Catalog lookup at /data.json
 *  - Multiple distribution requests at /resource/...
 *  - Error cases (404, unsupported host)
 *  - Leading comma response quirk
 *  - Aggregation correctness and sorting
 */
@IsTest
public class CMSDataServiceTest {

    /**
     * @description Route matcher for endpoint substring to response.
     */
    private class CMSRoute {
        String contains;
        Integer code;
        String body;
        CMSRoute(String contains, Integer code, String body) {
            this.contains = contains;
            this.code = code;
            this.body = body;
        }
    }

    /**
     * @description Multi-route HttpCalloutMock returning first matching route by endpoint substring.
     */
    private class CMSMultiMock implements HttpCalloutMock {
        private List<CMSRoute> routes = new List<CMSRoute>();

        public CMSMultiMock add(String contains, Integer code, String body) {
            routes.add(new CMSRoute(contains, code, body));
            return this;
        }

        public HTTPResponse respond(HTTPRequest request) {
            HttpResponse response = new HttpResponse();
            String endpoint = request.getEndpoint();

            for (CMSRoute r : routes) {
                if (endpoint != null && r.contains != null && endpoint.contains(r.contains)) {
                    response.setStatusCode(r.code);
                    if (r.body != null) response.setBody(r.body);
                    response.setHeader('Content-Type', 'application/json');
                    return response;
                }
            }

            // Default: no route matched
            response.setStatusCode(404);
            response.setBody('{"error":"No matching mock route for: ' + endpoint + '"}');
            response.setHeader('Content-Type', 'application/json');
            return response;
        }
    }

    // -----------------------------
    // Helper JSON payload builders
    // -----------------------------

    /**
     * @description Builds catalog JSON for target dataset with distributions.
     * Catalog JSON with the dataset title that CMSDataService is targeting.
     * The service skips the first distribution when it has a "format" key; we include it to exercise that logic.
     */
    private static String buildCatalogWithDistributions(List<String> accessUrls) {
        // Build distribution array entries with "format" so they get considered by extractAccessUrls
        // First entry will be present and have "format", which the code will skip (duplicate-avoid logic).
        List<String> parts = new List<String>();
        for (String url : accessUrls) {
            parts.add('{"format":"json","accessURL":"' + url + '"}');
        }
        String distributions = String.join(parts, ',');
        return '{"dataset":[{"title":"Payroll Based Journal Daily Nurse Staffing","distribution":[' + distributions + ']}]}';
    }

    // ---------------------------------------
    // Tests
    // ---------------------------------------

    /**
     * @description Successful retrieval across multiple distributions:
     * - First distribution skipped
     * - One normal https URL
     * - One http URL that should be normalized to https
     */
    @IsTest
    static void testGetNursingHomeStaffingSuccess() {
        // First distribution (d0) will be skipped by extractAccessUrls
        String catalog = buildCatalogWithDistributions(new List<String>{
            'https://data.cms.gov/resource/d0.json',
            'https://data.cms.gov/resource/d1.json',
            'http://data.cms.gov/resource/d2.json'
        });

        String d1 = '[' +
            '{"PROVNUM":"015009","PROVNAME":"BURNS NURSING HOME, INC.","CITY":"RUSSELLVILLE","STATE":"AL","CY_Qtr":"2025Q1",' +
            '"MDScensus":51,"Hrs_RN_ctr":1.50,"Hrs_LPN_ctr":2.00,"Hrs_CNA_ctr":3.00}' +
        ']';

        String d2 = '[' +
            '{"PROVNUM":"015009","PROVNAME":"BURNS NURSING HOME, INC.","CITY":"RUSSELLVILLE","STATE":"AL","CY_Qtr":"2024Q4",' +
            '"MDScensus":52,"Hrs_RN_ctr":1.00,"Hrs_LPN_ctr":2.00,"Hrs_CNA_ctr":4.00}' +
        ']';

        Test.setMock(HttpCalloutMock.class,
            new CMSMultiMock()
                .add('data.json', 200, catalog)
                .add('/resource/d1.json', 200, d1)
                // Note: service will normalize http -> https; we just match on path
                .add('/resource/d2.json', 200, d2)
        );

        Test.startTest();
        List<CMSHospitalStaffing> result = CMSDataService.getNursingHomeStaffing('015009');
        Test.stopTest();

        System.assertNotEquals(null, result, 'Result should not be null');
        System.assertEquals(2, result.size(), 'Should combine results from two distributions');

        // Spot check a few fields
        CMSHospitalStaffing r1 = result[0];
        System.assertEquals('015009', r1.PROVNUM, 'Provider number should match');
        System.assertEquals('BURNS NURSING HOME, INC.', r1.PROVNAME, 'Provider name should match');

        // Ensure both quarters present
        Set<String> quarters = new Set<String>();
        for (CMSHospitalStaffing r : result) {
            quarters.add(r.CY_Qtr);
        }
        System.assert(quarters.contains('2025Q1') && quarters.contains('2024Q4'), 'Should contain both quarters from d1 and d2');
    }

    /**
     * @description Handling of malformed JSON with leading comma.
     */
    @IsTest
    static void testGetNursingHomeStaffingLeadingCommaFix() {
        String catalog = buildCatalogWithDistributions(new List<String>{
            'https://data.cms.gov/resource/d0.json',
            'https://data.cms.gov/resource/d1.json'
        });

        String leadingComma = ',[' +
            '{"PROVNUM":"015009","PROVNAME":"BURNS NURSING HOME, INC.","CITY":"RUSSELLVILLE","STATE":"AL"}' +
        ']';

        Test.setMock(HttpCalloutMock.class,
            new CMSMultiMock()
                .add('data.json', 200, catalog)
                .add('/resource/d1.json', 200, leadingComma)
        );

        Test.startTest();
        List<CMSHospitalStaffing> result = CMSDataService.getNursingHomeStaffing('015009');
        Test.stopTest();

        System.assertNotEquals(null, result, 'Result should not be null');
        System.assertEquals(1, result.size(), 'Should return one record after trimming leading comma');
        System.assertEquals('015009', result[0].PROVNUM, 'Provider number should match');
    }

    /**
     * @description Empty response handling: distribution returns an empty array.
     */
    @IsTest
    static void testGetNursingHomeStaffingEmptyResponse() {
        String catalog = buildCatalogWithDistributions(new List<String>{
            'https://data.cms.gov/resource/d1.json'
        });

        Test.setMock(HttpCalloutMock.class,
            new CMSMultiMock()
                .add('data.json', 200, catalog)
                .add('/resource/d1.json', 200, '[]')
        );

        Test.startTest();
        List<CMSHospitalStaffing> result = CMSDataService.getNursingHomeStaffing('015009');
        Test.stopTest();

        System.assertNotEquals(null, result, 'Result should not be null');
        System.assertEquals(0, result.size(), 'Should return empty list');
    }

    /**
     * @description Error response from CMS API (404 on catalog call).
     */
    @IsTest
    static void testGetNursingHomeStaffingAPIError() {
        Test.setMock(HttpCalloutMock.class,
            new CMSMultiMock()
                .add('data.json', 404, '{"error":"Dataset not found"}')
        );

        Test.startTest();
        try {
            CMSDataService.getNursingHomeStaffing('015009');
            System.assert(false, 'Should have thrown AuraHandledException');
        } catch (AuraHandledException e) {
            System.assert(true, 'Caught AuraHandledException as expected');
        }
        Test.stopTest();
    }

    /**
     * @description Unsupported host in distribution accessURL.
     * Service should throw an AuraHandledException indicating only data.cms.gov is permitted.
     */
    @IsTest
    static void testGetNursingHomeStaffingUnsupportedHost() {
        String catalog = buildCatalogWithDistributions(new List<String>{
            'https://data.cms.gov/resource/d0.json',
            'https://example.com/api/dx' // Unsupported host
        });

        Test.setMock(HttpCalloutMock.class,
            new CMSMultiMock()
                .add('data.json', 200, catalog)
        );

        Test.startTest();
        try {
            CMSDataService.getNursingHomeStaffing('015009');
            System.assert(false, 'Should have thrown AuraHandledException for unsupported host');
        } catch (AuraHandledException e) {
            System.assert(true, 'Caught AuraHandledException as expected');
        }
        Test.stopTest();
    }

    /**
     * @description Aggregation returns sums per quarter and sorted quarter labels.
     */
    @IsTest
    static void testGetNursingHomeStaffingAggregates() {
        String catalog = buildCatalogWithDistributions(new List<String>{
            'https://data.cms.gov/resource/d0.json',
            'https://data.cms.gov/resource/d1.json',
            'https://data.cms.gov/resource/d2.json'
        });

        // d1 provides two rows both in 2025Q1
        String d1 = '[' +
            '{"PROVNUM":"015009","CY_Qtr":"2025Q1","Hrs_CNA_ctr":1.0,"Hrs_LPN_ctr":2.0,"Hrs_RN_ctr":3.0},' +
            '{"PROVNUM":"015009","CY_Qtr":"2025Q1","Hrs_CNA_ctr":0.5,"Hrs_LPN_ctr":1.5,"Hrs_RN_ctr":2.5}' +
        ']';

        // d2 provides one row for 2024Q4
        String d2 = '[' +
            '{"PROVNUM":"015009","CY_Qtr":"2024Q4","Hrs_CNA_ctr":4.0,"Hrs_LPN_ctr":2.0,"Hrs_RN_ctr":1.0}' +
        ']';

        Test.setMock(HttpCalloutMock.class,
            new CMSMultiMock()
                .add('data.json', 200, catalog)
                .add('/resource/d1.json', 200, d1)
                .add('/resource/d2.json', 200, d2)
        );

        Test.startTest();
        CMSDataService.StaffingAggregate agg = CMSDataService.getNursingHomeStaffingAggregates('015009');
        Test.stopTest();

        System.assertNotEquals(null, agg, 'Aggregate should not be null');
        System.assertNotEquals(null, agg.quarters, 'Quarters should not be null');
        System.assertEquals(2, agg.quarters.size(), 'Should have 2 quarters');

        // Quarters must be sorted ascending
        System.assertEquals('2024Q4', agg.quarters[0], 'First quarter should be 2024Q4');
        System.assertEquals('2025Q1', agg.quarters[1], 'Second quarter should be 2025Q1');

        // Validate sums
        // 2024Q4 totals
        System.assertEquals(4.0, agg.cna[0], '2024Q4 CNA sum mismatch');
        System.assertEquals(2.0, agg.lpn[0], '2024Q4 LPN sum mismatch');
        System.assertEquals(1.0, agg.rn[0],  '2024Q4 RN sum mismatch');

        // 2025Q1 totals = (1.0+0.5)=1.5 CNA, (2.0+1.5)=3.5 LPN, (3.0+2.5)=5.5 RN
        System.assertEquals(1.5, agg.cna[1], '2025Q1 CNA sum mismatch');
        System.assertEquals(3.5, agg.lpn[1], '2025Q1 LPN sum mismatch');
        System.assertEquals(5.5, agg.rn[1],  '2025Q1 RN sum mismatch');
    }

    /**
     * @description Invalid parameters: null and blank providerNumber should throw before callouts.
     */
    @IsTest
    static void testGetNursingHomeStaffingInvalidParams() {
        Test.startTest();

        // Null provider number
        try {
            CMSDataService.getNursingHomeStaffing(null);
            System.assert(false, 'Should have thrown AuraHandledException for null provider');
        } catch (AuraHandledException e) {
            System.assert(true, 'Caught AuraHandledException as expected');
        }

        // Blank provider number
        try {
            CMSDataService.getNursingHomeStaffing('');
            System.assert(false, 'Should have thrown AuraHandledException for blank provider');
        } catch (AuraHandledException e) {
            System.assert(true, 'Caught AuraHandledException as expected');
        }

        Test.stopTest();
    }

    /**
     * @description CMSHospitalStaffing.parse helper remains functional.
     */
    @IsTest
    static void testCMSHospitalStaffingParse() {
        String jsonString =
            '{"PROVNUM":"015009","PROVNAME":"BURNS NURSING HOME, INC.","MDScensus":51,"Hrs_RN":40.27}';

        Test.startTest();
        CMSHospitalStaffing result = CMSHospitalStaffing.parse(jsonString);
        Test.stopTest();

        System.assertNotEquals(null, result, 'Parse result should not be null');
        System.assertEquals('015009', result.PROVNUM, 'PROVNUM should match');
        System.assertEquals('BURNS NURSING HOME, INC.', result.PROVNAME, 'PROVNAME should match');
        System.assertEquals(51, result.MDScensus, 'MDScensus should match');
        System.assertEquals(40.27, result.Hrs_RN, 'Hrs_RN should match');
    }
}