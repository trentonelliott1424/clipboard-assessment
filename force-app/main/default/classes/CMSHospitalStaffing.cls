/**
 * Wrapper class for CMS Hospital Staffing data from data.cms.gov API with required rows
 * This class represents individual staffing records from the CMS Nursing Homes dataset
 */
public class CMSHospitalStaffing {
    @AuraEnabled
    public String PROVNUM { get; set; }           // Provider number
    @AuraEnabled
    public String PROVNAME { get; set; }          // Provider name
    @AuraEnabled
    public String CY_Qtr { get; set; }            // Calendar year quarter
    @AuraEnabled
    public Decimal MDScensus { get; set; }        // MDS census (resident count)

    // Totals and contractor hour fields used in aggregation/tests
    @AuraEnabled
    public Decimal Hrs_RN { get; set; }           // Hours - RN total
    @AuraEnabled
    public Decimal Hrs_RN_ctr { get; set; }       // Hours - RN contract
    @AuraEnabled
    public Decimal Hrs_LPN_ctr { get; set; }      // Hours - LPN contract
    @AuraEnabled
    public Decimal Hrs_CNA_ctr { get; set; }      // Hours - CNA contract

    // Parse JSON string into CMSHospitalStaffing object
    public static CMSHospitalStaffing parse(String jsonString) {
        return (CMSHospitalStaffing) JSON.deserialize(jsonString, CMSHospitalStaffing.class);
    }
}