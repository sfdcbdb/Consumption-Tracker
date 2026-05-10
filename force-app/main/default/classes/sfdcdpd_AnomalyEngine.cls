/**
 * Core anomaly detection engine for the Consumption Tracker.
 * Compares current credit consumption against rolling statistical baselines
 * and publishes platform events when anomalies are detected.
 */
public with sharing class sfdcdpd_AnomalyEngine {

    private static final Decimal DEFAULT_SIGMA = 2.0;
    private static final Integer ROLLING_WINDOW_HOURS = 168; // 7 days
    private static final Decimal SMOOTHING_FACTOR = 0.1; // EMA alpha

    /**
     * Evaluates a batch of new consumption snapshots against baselines.
     * Fires CostAlert platform events for any anomalies found.
     */
    public static void evaluate(List<sfdcdpd_Credit_Usage__c> snapshots) {
        if (snapshots == null || snapshots.isEmpty()) {
            return;
        }

        Set<String> resourceTypes = new Set<String>();
        for (sfdcdpd_Credit_Usage__c snap : snapshots) {
            resourceTypes.add(snap.sfdcdpd_Resource_Type__c);
        }

        Map<String, sfdcdpd_Usage_Baseline__c> baselinesByType = getBaselines(resourceTypes);
        Map<String, sfdcdpd_Alert_Configuration__c> configsByType = getAlertConfigs(resourceTypes);
        List<sfdcdpd_Cost_Alert__e> alerts = new List<sfdcdpd_Cost_Alert__e>();
        List<sfdcdpd_Alert_History__c> historyRecords = new List<sfdcdpd_Alert_History__c>();
        List<sfdcdpd_Usage_Baseline__c> baselinesToUpsert = new List<sfdcdpd_Usage_Baseline__c>();

        for (sfdcdpd_Credit_Usage__c snap : snapshots) {
            String resType = snap.sfdcdpd_Resource_Type__c;
            sfdcdpd_Usage_Baseline__c baseline = baselinesByType.get(resType);
            sfdcdpd_Alert_Configuration__c config = configsByType.get(resType);
            if (config == null) {
                config = configsByType.get('All');
            }

            if (baseline == null) {
                baseline = createInitialBaseline(snap);
                baselinesByType.put(resType, baseline);
                baselinesToUpsert.add(baseline);
                continue;
            }

            Decimal sigmaThreshold = config != null && config.sfdcdpd_Sigma_Threshold__c != null
                ? config.sfdcdpd_Sigma_Threshold__c
                : DEFAULT_SIGMA;

            AnomalyResult result = detectAnomaly(snap, baseline, sigmaThreshold);

            if (result.isAnomaly || isHardLimitBreached(snap, config)) {
                sfdcdpd_Cost_Alert__e alert = buildAlert(snap, baseline, result);
                alerts.add(alert);

                sfdcdpd_Alert_History__c history = buildAlertHistory(snap, baseline, result, config);
                historyRecords.add(history);
            }

            updateBaseline(baseline, snap.sfdcdpd_Credits_Consumed__c);
            baselinesToUpsert.add(baseline);
        }

        if (!baselinesToUpsert.isEmpty()) {
            upsert baselinesToUpsert;
        }
        if (!historyRecords.isEmpty()) {
            insert historyRecords;
        }
        if (!alerts.isEmpty()) {
            List<Database.SaveResult> results = EventBus.publish(alerts);
            logPublishResults(results);
        }
    }

    /**
     * Recalculates baselines from historical data. Run as a maintenance operation.
     */
    public static void recalculateBaselines() {
        DateTime windowStart = DateTime.now().addHours(-ROLLING_WINDOW_HOURS);

        List<AggregateResult> aggregates = [
            SELECT sfdcdpd_Resource_Type__c resType,
                   AVG(sfdcdpd_Credits_Consumed__c) avgCredits,
                   COUNT(Id) sampleCount
            FROM sfdcdpd_Credit_Usage__c
            WHERE sfdcdpd_Timestamp__c >= :windowStart
            WITH SECURITY_ENFORCED
            GROUP BY sfdcdpd_Resource_Type__c
        ];

        Map<String, sfdcdpd_Usage_Baseline__c> existingBaselines = new Map<String, sfdcdpd_Usage_Baseline__c>();
        for (sfdcdpd_Usage_Baseline__c bl : [
            SELECT Id, sfdcdpd_Resource_Type__c
            FROM sfdcdpd_Usage_Baseline__c
            WITH SECURITY_ENFORCED
        ]) {
            existingBaselines.put(bl.sfdcdpd_Resource_Type__c, bl);
        }

        List<sfdcdpd_Usage_Baseline__c> toUpsert = new List<sfdcdpd_Usage_Baseline__c>();

        for (AggregateResult agg : aggregates) {
            String resType = (String) agg.get('resType');
            Decimal avgCredits = (Decimal) agg.get('avgCredits');
            Integer sampleCount = (Integer) agg.get('sampleCount');

            Decimal stdDev = calculateStdDev(resType, avgCredits, windowStart);

            sfdcdpd_Usage_Baseline__c baseline = existingBaselines.containsKey(resType)
                ? existingBaselines.get(resType)
                : new sfdcdpd_Usage_Baseline__c();

            baseline.sfdcdpd_Resource_Type__c = resType;
            baseline.sfdcdpd_Avg_Hourly__c = avgCredits;
            baseline.sfdcdpd_Std_Dev__c = stdDev;
            baseline.sfdcdpd_Sample_Size__c = sampleCount;
            baseline.sfdcdpd_Last_Calculated__c = DateTime.now();
            toUpsert.add(baseline);
        }

        if (!toUpsert.isEmpty()) {
            upsert toUpsert;
        }
    }

    private static AnomalyResult detectAnomaly(
        sfdcdpd_Credit_Usage__c snapshot,
        sfdcdpd_Usage_Baseline__c baseline,
        Decimal sigmaThreshold
    ) {
        AnomalyResult result = new AnomalyResult();
        result.isAnomaly = false;

        if (baseline.sfdcdpd_Std_Dev__c == null || baseline.sfdcdpd_Std_Dev__c == 0) {
            return result;
        }

        Decimal deviation = snapshot.sfdcdpd_Credits_Consumed__c - baseline.sfdcdpd_Avg_Hourly__c;
        result.sigmaDistance = deviation / baseline.sfdcdpd_Std_Dev__c;
        result.isAnomaly = result.sigmaDistance > sigmaThreshold;

        return result;
    }

    private static Boolean isHardLimitBreached(
        sfdcdpd_Credit_Usage__c snapshot,
        sfdcdpd_Alert_Configuration__c config
    ) {
        return config != null
            && config.sfdcdpd_Credits_Per_Hour_Limit__c != null
            && snapshot.sfdcdpd_Credits_Consumed__c > config.sfdcdpd_Credits_Per_Hour_Limit__c;
    }

    private static sfdcdpd_Cost_Alert__e buildAlert(
        sfdcdpd_Credit_Usage__c snapshot,
        sfdcdpd_Usage_Baseline__c baseline,
        AnomalyResult result
    ) {
        String message = String.format(
            'Anomaly detected for {0}: current usage {1} credits/hr vs expected {2} credits/hr ({3}σ above baseline).',
            new List<String>{
                snapshot.sfdcdpd_Resource_Type__c,
                String.valueOf(snapshot.sfdcdpd_Credits_Consumed__c.setScale(0)),
                String.valueOf(baseline.sfdcdpd_Avg_Hourly__c.setScale(0)),
                String.valueOf(result.sigmaDistance.setScale(1))
            }
        );

        if (String.isNotBlank(snapshot.sfdcdpd_Job_Name__c)) {
            message += ' Possible source: ' + snapshot.sfdcdpd_Job_Name__c + '.';
        }

        return new sfdcdpd_Cost_Alert__e(
            sfdcdpd_Resource_Type__c = snapshot.sfdcdpd_Resource_Type__c,
            sfdcdpd_Current_Usage__c = snapshot.sfdcdpd_Credits_Consumed__c,
            sfdcdpd_Expected_Usage__c = baseline.sfdcdpd_Avg_Hourly__c,
            sfdcdpd_Sigma_Distance__c = result.sigmaDistance,
            sfdcdpd_Message__c = message
        );
    }

    private static sfdcdpd_Alert_History__c buildAlertHistory(
        sfdcdpd_Credit_Usage__c snapshot,
        sfdcdpd_Usage_Baseline__c baseline,
        AnomalyResult result,
        sfdcdpd_Alert_Configuration__c config
    ) {
        return new sfdcdpd_Alert_History__c(
            sfdcdpd_Alert_Configuration__c = config?.Id,
            sfdcdpd_Detected_At__c = DateTime.now(),
            sfdcdpd_Actual_Value__c = snapshot.sfdcdpd_Credits_Consumed__c,
            sfdcdpd_Expected_Value__c = baseline.sfdcdpd_Avg_Hourly__c,
            sfdcdpd_Sigma_Distance__c = result.sigmaDistance,
            sfdcdpd_Resource_Type__c = snapshot.sfdcdpd_Resource_Type__c,
            sfdcdpd_Status__c = 'New',
            sfdcdpd_Message__c = 'Usage of ' + snapshot.sfdcdpd_Credits_Consumed__c.setScale(0)
                + ' credits/hr is ' + result.sigmaDistance.setScale(1) + 'σ above baseline ('
                + baseline.sfdcdpd_Avg_Hourly__c.setScale(0) + ' credits/hr).'
        );
    }

    private static sfdcdpd_Usage_Baseline__c createInitialBaseline(sfdcdpd_Credit_Usage__c snapshot) {
        return new sfdcdpd_Usage_Baseline__c(
            sfdcdpd_Resource_Type__c = snapshot.sfdcdpd_Resource_Type__c,
            sfdcdpd_Avg_Hourly__c = snapshot.sfdcdpd_Credits_Consumed__c,
            sfdcdpd_Std_Dev__c = 0,
            sfdcdpd_Sample_Size__c = 1,
            sfdcdpd_Last_Calculated__c = DateTime.now()
        );
    }

    @TestVisible
    private static void updateBaseline(sfdcdpd_Usage_Baseline__c baseline, Decimal newValue) {
        Decimal oldAvg = baseline.sfdcdpd_Avg_Hourly__c != null ? baseline.sfdcdpd_Avg_Hourly__c : 0;
        Decimal newAvg = oldAvg + SMOOTHING_FACTOR * (newValue - oldAvg);
        Decimal deviation = newValue - newAvg;
        Decimal oldVariance = baseline.sfdcdpd_Std_Dev__c != null
            ? baseline.sfdcdpd_Std_Dev__c * baseline.sfdcdpd_Std_Dev__c : 0;
        Decimal newVariance = (1 - SMOOTHING_FACTOR) * (oldVariance + SMOOTHING_FACTOR * deviation * deviation);

        baseline.sfdcdpd_Avg_Hourly__c = newAvg;
        baseline.sfdcdpd_Std_Dev__c = Math.sqrt(newVariance.doubleValue());
        baseline.sfdcdpd_Sample_Size__c = (baseline.sfdcdpd_Sample_Size__c != null
            ? baseline.sfdcdpd_Sample_Size__c : 0) + 1;
        baseline.sfdcdpd_Last_Calculated__c = DateTime.now();
    }

    private static Decimal calculateStdDev(String resourceType, Decimal mean, DateTime windowStart) {
        List<sfdcdpd_Credit_Usage__c> records = [
            SELECT sfdcdpd_Credits_Consumed__c
            FROM sfdcdpd_Credit_Usage__c
            WHERE sfdcdpd_Resource_Type__c = :resourceType
                AND sfdcdpd_Timestamp__c >= :windowStart
            WITH SECURITY_ENFORCED
            LIMIT 2000
        ];

        if (records.isEmpty()) {
            return 0;
        }

        Decimal sumSquaredDiffs = 0;
        for (sfdcdpd_Credit_Usage__c rec : records) {
            Decimal diff = rec.sfdcdpd_Credits_Consumed__c - mean;
            sumSquaredDiffs += diff * diff;
        }
        return Math.sqrt((sumSquaredDiffs / records.size()).doubleValue());
    }

    private static Map<String, sfdcdpd_Usage_Baseline__c> getBaselines(Set<String> resourceTypes) {
        Map<String, sfdcdpd_Usage_Baseline__c> result = new Map<String, sfdcdpd_Usage_Baseline__c>();
        for (sfdcdpd_Usage_Baseline__c bl : [
            SELECT Id, sfdcdpd_Resource_Type__c, sfdcdpd_Avg_Hourly__c,
                   sfdcdpd_Std_Dev__c, sfdcdpd_Sample_Size__c, sfdcdpd_Last_Calculated__c
            FROM sfdcdpd_Usage_Baseline__c
            WHERE sfdcdpd_Resource_Type__c IN :resourceTypes
            WITH SECURITY_ENFORCED
        ]) {
            result.put(bl.sfdcdpd_Resource_Type__c, bl);
        }
        return result;
    }

    private static Map<String, sfdcdpd_Alert_Configuration__c> getAlertConfigs(Set<String> resourceTypes) {
        Set<String> queryTypes = new Set<String>(resourceTypes);
        queryTypes.add('All');

        Map<String, sfdcdpd_Alert_Configuration__c> result = new Map<String, sfdcdpd_Alert_Configuration__c>();
        for (sfdcdpd_Alert_Configuration__c cfg : [
            SELECT Id, sfdcdpd_Resource_Type__c, sfdcdpd_Sigma_Threshold__c,
                   sfdcdpd_Credits_Per_Hour_Limit__c, sfdcdpd_Notification_Channel__c,
                   sfdcdpd_Is_Active__c
            FROM sfdcdpd_Alert_Configuration__c
            WHERE sfdcdpd_Resource_Type__c IN :queryTypes
                AND sfdcdpd_Is_Active__c = true
            WITH SECURITY_ENFORCED
        ]) {
            result.put(cfg.sfdcdpd_Resource_Type__c, cfg);
        }
        return result;
    }

    private static void logPublishResults(List<Database.SaveResult> results) {
        for (Database.SaveResult sr : results) {
            if (!sr.isSuccess()) {
                for (Database.Error err : sr.getErrors()) {
                    System.debug(LoggingLevel.ERROR,
                        'Consumption Tracker: Failed to publish CostAlert event: ' + err.getMessage());
                }
            }
        }
    }

    @TestVisible
    private class AnomalyResult {
        public Boolean isAnomaly;
        public Decimal sigmaDistance;
    }
}
