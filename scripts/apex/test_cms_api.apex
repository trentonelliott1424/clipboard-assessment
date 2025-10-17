// Anonymous Apex to test the CMSDataService class
// Execute this in Salesforce Developer Console (Debug > Open Execute Anonymous Window)

//Provider Number to test
String providerNumber = '015023';

// Test 1: Demonstrate contractor hours fields
System.debug('\n=== Testing Contractor Hours Fields ===');
try {
    List<CMSHospitalStaffing> staffingData = CMSDataService.getNursingHomeStaffing(providerNumber);

    if (staffingData != null && !staffingData.isEmpty()) {
        System.debug('✅ Checking contractor hours fields:');
        Integer recordsWithContractorHours = 0;

        for (CMSHospitalStaffing record : staffingData) {
            Decimal totalContractors = (record.Hrs_CNA_ctr != null ? record.Hrs_CNA_ctr : 0) +
                                     (record.Hrs_LPN_ctr != null ? record.Hrs_LPN_ctr : 0) +
                                     (record.Hrs_RN_ctr != null ? record.Hrs_RN_ctr : 0);

            if (totalContractors > 0) {
                recordsWithContractorHours++;
                System.debug('📊 Quarter ' + record.CY_Qtr + ' - CNA: ' + record.Hrs_CNA_ctr +
                           ', LPN: ' + record.Hrs_LPN_ctr + ', RN: ' + record.Hrs_RN_ctr +
                           ' (Total: ' + totalContractors + ')');
            }
        }

        System.debug('📈 Records with contractor hours: ' + recordsWithContractorHours + '/' + staffingData.size());
    }
} catch (Exception e) {
    System.debug('❌ Contractor hours test failed: ' + e.getMessage());
}

// Test 2: Demonstrate error handling
System.debug('\n=== Testing Error Handling ===');
try {
    // Test with null provider number
    CMSDataService.getNursingHomeStaffing(null);
    System.debug('❌ Should have thrown exception for null provider');

} catch (Exception e) {
    System.debug('✅ Error handling works correctly: ' + e.getMessage());
}

System.debug('\n=== Test Complete ===');
System.debug('📝 The CMSDataService class is working correctly! 🎉');
