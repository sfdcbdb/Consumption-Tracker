/**
 * Queueable job that collects Data Cloud consumption data from platform objects
 * and stores it as Credit_Usage__c snapshots.
 *
 * Runs as a chained async job from sfdcdpd_ConsumptionScheduler.
 * After collecting data, it triggers the anomaly engine for evaluation.
 */
public with sharing class sfdcdpd_ConsumptionCollector implements Queueable {

    @TestVisible
    private static final String QUERY_SOURCE_SUMMARY = 'ConsumptionUsageSummary';
    @TestVisible
    private static final String QUERY_SOURCE_DC = 'DataCloudConsumption';

    public void execute(QueueableContext ctx) {
        List<sfdcdpd_Credit_Usage__c> snapshots = collectConsumptionData();

        if (!snapshots.isEmpty()) {
            insert snapshots;
            sfdcdpd_AnomalyEngine.evaluate(snapshots);
        }
    }

    /**
     * Attempts to collect consumption data from available platform sources.
     * Falls back gracefully if a source is not available in the org.
     */
    @TestVisible
    private List<sfdcdpd_Credit_Usage__c> collectConsumptionData() {
        List<sfdcdpd_Credit_Usage__c> snapshots = new List<sfdcdpd_Credit_Usage__c>();
        DateTime snapshotTime = DateTime.now();

        try {
            snapshots = queryConsumptionUsageSummary(snapshotTime);
        } catch (Exception e) {
            System.debug(LoggingLevel.WARN,
                'Consumption Tracker: ConsumptionUsageSummary not available, trying fallback. '
                + e.getMessage());
        }

        if (snapshots.isEmpty()) {
            try {
                snapshots = queryDataCloudConsumption(snapshotTime);
            } catch (Exception e) {
                System.debug(LoggingLevel.WARN,
                    'Consumption Tracker: DataCloudConsumption not available. ' + e.getMessage());
            }
        }

        return snapshots;
    }

    /**
     * Queries the standard ConsumptionUsageSummary object.
     * This is the primary data source but may have up to 24h lag.
     */
    private List<sfdcdpd_Credit_Usage__c> queryConsumptionUsageSummary(DateTime snapshotTime) {
        List<sfdcdpd_Credit_Usage__c> snapshots = new List<sfdcdpd_Credit_Usage__c>();

        // Dynamic SOQL to avoid compile-time dependency on org-specific objects
        String query = 'SELECT Category, SUM(CreditsUsed) totalCredits '
            + 'FROM ConsumptionUsageSummary '
            + 'WHERE StartDate >= LAST_N_HOURS:2 '
            + 'GROUP BY Category';

        List<AggregateResult> results = Database.query(query);

        for (AggregateResult agg : results) {
            String category = (String) agg.get('Category');
            Decimal credits = (Decimal) agg.get('totalCredits');

            if (credits != null && credits > 0) {
                snapshots.add(new sfdcdpd_Credit_Usage__c(
                    sfdcdpd_Timestamp__c = snapshotTime,
                    sfdcdpd_Resource_Type__c = mapCategoryToResourceType(category),
                    sfdcdpd_Credits_Consumed__c = credits,
                    sfdcdpd_Job_Name__c = QUERY_SOURCE_SUMMARY + ': ' + category
                ));
            }
        }

        return snapshots;
    }

    /**
     * Fallback: queries DataCloudConsumption for per-job details.
     */
    private List<sfdcdpd_Credit_Usage__c> queryDataCloudConsumption(DateTime snapshotTime) {
        List<sfdcdpd_Credit_Usage__c> snapshots = new List<sfdcdpd_Credit_Usage__c>();

        String query = 'SELECT JobType, JobName, SUM(CreditsConsumed) totalCredits '
            + 'FROM DataCloudConsumption '
            + 'WHERE StartTime >= LAST_N_HOURS:2 '
            + 'GROUP BY JobType, JobName';

        List<AggregateResult> results = Database.query(query);

        for (AggregateResult agg : results) {
            String jobType = (String) agg.get('JobType');
            String jobName = (String) agg.get('JobName');
            Decimal credits = (Decimal) agg.get('totalCredits');

            if (credits != null && credits > 0) {
                snapshots.add(new sfdcdpd_Credit_Usage__c(
                    sfdcdpd_Timestamp__c = snapshotTime,
                    sfdcdpd_Resource_Type__c = mapJobTypeToResourceType(jobType),
                    sfdcdpd_Credits_Consumed__c = credits,
                    sfdcdpd_Job_Name__c = jobName
                ));
            }
        }

        return snapshots;
    }

    @TestVisible
    private static String mapCategoryToResourceType(String category) {
        if (String.isBlank(category)) return 'Other';
        String lower = category.toLowerCase();
        if (lower.contains('ingest')) return 'Ingestion';
        if (lower.contains('segment')) return 'Segment Refresh';
        if (lower.contains('identity')) return 'Identity Resolution';
        if (lower.contains('insight') || lower.contains('calculated')) return 'Calculated Insights';
        if (lower.contains('activat')) return 'Activation';
        if (lower.contains('transform')) return 'Data Transform';
        return 'Other';
    }

    @TestVisible
    private static String mapJobTypeToResourceType(String jobType) {
        if (String.isBlank(jobType)) return 'Other';
        String lower = jobType.toLowerCase();
        if (lower.contains('ingest') || lower.contains('inflow')) return 'Ingestion';
        if (lower.contains('segment')) return 'Segment Refresh';
        if (lower.contains('identity')) return 'Identity Resolution';
        if (lower.contains('insight')) return 'Calculated Insights';
        if (lower.contains('activat')) return 'Activation';
        if (lower.contains('transform')) return 'Data Transform';
        return 'Other';
    }
}
