/**
 * Batch job to recalculate all usage baselines from historical data.
 * Run daily or on-demand to keep baselines accurate.
 *
 *   Database.executeBatch(new sfdcdpd_BaselineRecalcBatch(), 200);
 */
public with sharing class sfdcdpd_BaselineRecalcBatch implements Database.Batchable<SObject>, Schedulable {

    private static final Integer ROLLING_WINDOW_HOURS = 168;

    public void execute(SchedulableContext ctx) {
        Database.executeBatch(this, 200);
    }

    public Database.QueryLocator start(Database.BatchableContext ctx) {
        DateTime windowStart = DateTime.now().addHours(-ROLLING_WINDOW_HOURS);
        return Database.getQueryLocator([
            SELECT Id, sfdcdpd_Resource_Type__c, sfdcdpd_Credits_Consumed__c, sfdcdpd_Timestamp__c
            FROM sfdcdpd_Credit_Usage__c
            WHERE sfdcdpd_Timestamp__c >= :windowStart
            ORDER BY sfdcdpd_Resource_Type__c, sfdcdpd_Timestamp__c
        ]);
    }

    public void execute(Database.BatchableContext ctx, List<sfdcdpd_Credit_Usage__c> scope) {
        Map<String, List<Decimal>> valuesByType = new Map<String, List<Decimal>>();

        for (sfdcdpd_Credit_Usage__c usage : scope) {
            String resType = usage.sfdcdpd_Resource_Type__c;
            if (!valuesByType.containsKey(resType)) {
                valuesByType.put(resType, new List<Decimal>());
            }
            valuesByType.get(resType).add(usage.sfdcdpd_Credits_Consumed__c);
        }

        Map<String, sfdcdpd_Usage_Baseline__c> existingBaselines = new Map<String, sfdcdpd_Usage_Baseline__c>();
        for (sfdcdpd_Usage_Baseline__c bl : [
            SELECT Id, sfdcdpd_Resource_Type__c
            FROM sfdcdpd_Usage_Baseline__c
            WHERE sfdcdpd_Resource_Type__c IN :valuesByType.keySet()
            WITH SECURITY_ENFORCED
        ]) {
            existingBaselines.put(bl.sfdcdpd_Resource_Type__c, bl);
        }

        List<sfdcdpd_Usage_Baseline__c> toUpsert = new List<sfdcdpd_Usage_Baseline__c>();

        for (String resType : valuesByType.keySet()) {
            List<Decimal> values = valuesByType.get(resType);
            Decimal mean = calculateMean(values);
            Decimal stdDev = calculateStdDev(values, mean);

            sfdcdpd_Usage_Baseline__c baseline = existingBaselines.containsKey(resType)
                ? existingBaselines.get(resType)
                : new sfdcdpd_Usage_Baseline__c();

            baseline.sfdcdpd_Resource_Type__c = resType;
            baseline.sfdcdpd_Avg_Hourly__c = mean;
            baseline.sfdcdpd_Std_Dev__c = stdDev;
            baseline.sfdcdpd_Sample_Size__c = values.size();
            baseline.sfdcdpd_Last_Calculated__c = DateTime.now();
            toUpsert.add(baseline);
        }

        if (!toUpsert.isEmpty()) {
            upsert toUpsert;
        }
    }

    public void finish(Database.BatchableContext ctx) {
        System.debug(LoggingLevel.INFO, 'Consumption Tracker: Baseline recalculation complete.');
    }

    private Decimal calculateMean(List<Decimal> values) {
        if (values.isEmpty()) return 0;
        Decimal sum = 0;
        for (Decimal v : values) {
            sum += v;
        }
        return sum / values.size();
    }

    private Decimal calculateStdDev(List<Decimal> values, Decimal mean) {
        if (values.size() < 2) return 0;
        Decimal sumSquaredDiffs = 0;
        for (Decimal v : values) {
            Decimal diff = v - mean;
            sumSquaredDiffs += diff * diff;
        }
        return Math.sqrt((sumSquaredDiffs / values.size()).doubleValue());
    }
}
