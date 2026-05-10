/**
 * Apex controller for the Consumption Tracker LWC dashboard.
 * Provides data for charts, stats, and alert management.
 */
public with sharing class sfdcdpd_DashboardController {

    /**
     * Returns hourly consumption data for the chart.
     * @param daysBack Number of days to look back (default 7)
     * @param resourceType Filter by resource type (null = all)
     */
    @AuraEnabled(cacheable=true)
    public static List<ConsumptionDataPoint> getConsumptionData(Integer daysBack, String resourceType) {
        if (daysBack == null || daysBack <= 0) {
            daysBack = 7;
        }
        DateTime startTime = DateTime.now().addDays(-daysBack);

        String query = 'SELECT sfdcdpd_Timestamp__c, sfdcdpd_Resource_Type__c, '
            + 'SUM(sfdcdpd_Credits_Consumed__c) totalCredits '
            + 'FROM sfdcdpd_Credit_Usage__c '
            + 'WHERE sfdcdpd_Timestamp__c >= :startTime ';

        if (String.isNotBlank(resourceType) && resourceType != 'All') {
            query += 'AND sfdcdpd_Resource_Type__c = :resourceType ';
        }

        query += 'GROUP BY sfdcdpd_Timestamp__c, sfdcdpd_Resource_Type__c '
            + 'ORDER BY sfdcdpd_Timestamp__c ASC';

        List<AggregateResult> results = Database.query(query);
        List<ConsumptionDataPoint> dataPoints = new List<ConsumptionDataPoint>();

        for (AggregateResult agg : results) {
            ConsumptionDataPoint dp = new ConsumptionDataPoint();
            dp.timestamp = (DateTime) agg.get('sfdcdpd_Timestamp__c');
            dp.resourceType = (String) agg.get('sfdcdpd_Resource_Type__c');
            dp.credits = (Decimal) agg.get('totalCredits');
            dataPoints.add(dp);
        }

        return dataPoints;
    }

    /**
     * Returns summary statistics for the dashboard header.
     */
    @AuraEnabled(cacheable=true)
    public static DashboardSummary getDashboardSummary() {
        DashboardSummary summary = new DashboardSummary();

        DateTime todayStart = DateTime.newInstance(Date.today(), Time.newInstance(0, 0, 0, 0));
        DateTime monthStart = DateTime.newInstance(Date.today().toStartOfMonth(), Time.newInstance(0, 0, 0, 0));

        List<AggregateResult> todayAgg = [
            SELECT SUM(sfdcdpd_Credits_Consumed__c) total
            FROM sfdcdpd_Credit_Usage__c
            WHERE sfdcdpd_Timestamp__c >= :todayStart
            WITH SECURITY_ENFORCED
        ];
        summary.creditsToday = todayAgg.isEmpty() || todayAgg[0].get('total') == null
            ? 0 : (Decimal) todayAgg[0].get('total');

        List<AggregateResult> monthAgg = [
            SELECT SUM(sfdcdpd_Credits_Consumed__c) total
            FROM sfdcdpd_Credit_Usage__c
            WHERE sfdcdpd_Timestamp__c >= :monthStart
            WITH SECURITY_ENFORCED
        ];
        summary.creditsThisMonth = monthAgg.isEmpty() || monthAgg[0].get('total') == null
            ? 0 : (Decimal) monthAgg[0].get('total');

        List<AggregateResult> activeAlerts = [
            SELECT COUNT(Id) total
            FROM sfdcdpd_Alert_History__c
            WHERE sfdcdpd_Status__c = 'New'
            WITH SECURITY_ENFORCED
        ];
        summary.activeAlerts = activeAlerts.isEmpty() || activeAlerts[0].get('total') == null
            ? 0 : (Integer) activeAlerts[0].get('total');

        List<AggregateResult> breakdownAgg = [
            SELECT sfdcdpd_Resource_Type__c resType, SUM(sfdcdpd_Credits_Consumed__c) total
            FROM sfdcdpd_Credit_Usage__c
            WHERE sfdcdpd_Timestamp__c >= :monthStart
            WITH SECURITY_ENFORCED
            GROUP BY sfdcdpd_Resource_Type__c
            ORDER BY SUM(sfdcdpd_Credits_Consumed__c) DESC
        ];
        summary.breakdown = new List<ResourceBreakdown>();
        for (AggregateResult agg : breakdownAgg) {
            ResourceBreakdown rb = new ResourceBreakdown();
            rb.resourceType = (String) agg.get('resType');
            rb.credits = (Decimal) agg.get('total');
            summary.breakdown.add(rb);
        }

        return summary;
    }

    /**
     * Returns recent alert history with optional status filter.
     */
    @AuraEnabled(cacheable=true)
    public static List<sfdcdpd_Alert_History__c> getAlertHistory(String statusFilter, Integer limitCount) {
        if (limitCount == null || limitCount <= 0) {
            limitCount = 50;
        }

        String query = 'SELECT Id, Name, sfdcdpd_Detected_At__c, sfdcdpd_Resource_Type__c, '
            + 'sfdcdpd_Actual_Value__c, sfdcdpd_Expected_Value__c, sfdcdpd_Sigma_Distance__c, '
            + 'sfdcdpd_Status__c, sfdcdpd_Message__c, '
            + 'sfdcdpd_Alert_Configuration__r.Name '
            + 'FROM sfdcdpd_Alert_History__c ';

        if (String.isNotBlank(statusFilter) && statusFilter != 'All') {
            query += 'WHERE sfdcdpd_Status__c = :statusFilter ';
        }

        query += 'ORDER BY sfdcdpd_Detected_At__c DESC LIMIT :limitCount';

        return Database.query(query);
    }

    /**
     * Updates the status of an alert (acknowledge, resolve).
     */
    @AuraEnabled
    public static void updateAlertStatus(Id alertId, String newStatus) {
        sfdcdpd_Alert_History__c alert = [
            SELECT Id, sfdcdpd_Status__c
            FROM sfdcdpd_Alert_History__c
            WHERE Id = :alertId
            WITH SECURITY_ENFORCED
            LIMIT 1
        ];
        alert.sfdcdpd_Status__c = newStatus;
        update alert;
    }

    /**
     * Returns all alert configurations for the settings panel.
     */
    @AuraEnabled(cacheable=true)
    public static List<sfdcdpd_Alert_Configuration__c> getAlertConfigurations() {
        return [
            SELECT Id, Name, sfdcdpd_Resource_Type__c, sfdcdpd_Sigma_Threshold__c,
                   sfdcdpd_Credits_Per_Hour_Limit__c, sfdcdpd_Notification_Channel__c,
                   sfdcdpd_Is_Active__c
            FROM sfdcdpd_Alert_Configuration__c
            WITH SECURITY_ENFORCED
            ORDER BY sfdcdpd_Resource_Type__c
        ];
    }

    /**
     * Saves an alert configuration (insert or update).
     */
    @AuraEnabled
    public static sfdcdpd_Alert_Configuration__c saveAlertConfiguration(sfdcdpd_Alert_Configuration__c config) {
        upsert config;
        return config;
    }

    /**
     * Returns baselines for display in the technical details section.
     */
    @AuraEnabled(cacheable=true)
    public static List<sfdcdpd_Usage_Baseline__c> getUsageBaselines() {
        return [
            SELECT Id, sfdcdpd_Resource_Type__c, sfdcdpd_Avg_Hourly__c,
                   sfdcdpd_Std_Dev__c, sfdcdpd_Sample_Size__c, sfdcdpd_Last_Calculated__c
            FROM sfdcdpd_Usage_Baseline__c
            WITH SECURITY_ENFORCED
            ORDER BY sfdcdpd_Resource_Type__c
        ];
    }

    public class ConsumptionDataPoint {
        @AuraEnabled public DateTime timestamp;
        @AuraEnabled public String resourceType;
        @AuraEnabled public Decimal credits;
    }

    public class DashboardSummary {
        @AuraEnabled public Decimal creditsToday;
        @AuraEnabled public Decimal creditsThisMonth;
        @AuraEnabled public Integer activeAlerts;
        @AuraEnabled public List<ResourceBreakdown> breakdown;
    }

    public class ResourceBreakdown {
        @AuraEnabled public String resourceType;
        @AuraEnabled public Decimal credits;
    }
}
