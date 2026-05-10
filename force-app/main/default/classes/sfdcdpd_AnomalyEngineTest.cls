/**
 * Test class for the Consumption Tracker anomaly detection engine.
 * Covers baseline creation, anomaly detection, and alert publishing.
 */
@IsTest
private class sfdcdpd_AnomalyEngineTest {

    @TestSetup
    static void setupTestData() {
        sfdcdpd_Alert_Configuration__c config = new sfdcdpd_Alert_Configuration__c(
            Name = 'Default Ingestion Alert',
            sfdcdpd_Resource_Type__c = 'Ingestion',
            sfdcdpd_Sigma_Threshold__c = 2.0,
            sfdcdpd_Notification_Channel__c = 'Email',
            sfdcdpd_Is_Active__c = true,
            sfdcdpd_Credits_Per_Hour_Limit__c = 10000
        );
        insert config;

        sfdcdpd_Usage_Baseline__c baseline = new sfdcdpd_Usage_Baseline__c(
            sfdcdpd_Resource_Type__c = 'Ingestion',
            sfdcdpd_Avg_Hourly__c = 500,
            sfdcdpd_Std_Dev__c = 100,
            sfdcdpd_Sample_Size__c = 168,
            sfdcdpd_Last_Calculated__c = DateTime.now()
        );
        insert baseline;
    }

    @IsTest
    static void testNormalUsageNoAlert() {
        sfdcdpd_Credit_Usage__c normalSnapshot = new sfdcdpd_Credit_Usage__c(
            sfdcdpd_Timestamp__c = DateTime.now(),
            sfdcdpd_Resource_Type__c = 'Ingestion',
            sfdcdpd_Credits_Consumed__c = 600,
            sfdcdpd_Job_Name__c = 'Test Ingest Job'
        );

        Test.startTest();
        sfdcdpd_AnomalyEngine.evaluate(new List<sfdcdpd_Credit_Usage__c>{ normalSnapshot });
        Test.stopTest();

        List<sfdcdpd_Alert_History__c> alerts = [
            SELECT Id FROM sfdcdpd_Alert_History__c WHERE sfdcdpd_Resource_Type__c = 'Ingestion'
        ];
        Assert.areEqual(0, alerts.size(), 'No alert should fire for normal usage within 2σ');
    }

    @IsTest
    static void testAnomalyDetection() {
        sfdcdpd_Credit_Usage__c spikeSnapshot = new sfdcdpd_Credit_Usage__c(
            sfdcdpd_Timestamp__c = DateTime.now(),
            sfdcdpd_Resource_Type__c = 'Ingestion',
            sfdcdpd_Credits_Consumed__c = 5000,
            sfdcdpd_Job_Name__c = 'Runaway Flow'
        );

        Test.startTest();
        sfdcdpd_AnomalyEngine.evaluate(new List<sfdcdpd_Credit_Usage__c>{ spikeSnapshot });
        Test.stopTest();

        List<sfdcdpd_Alert_History__c> alerts = [
            SELECT Id, sfdcdpd_Actual_Value__c, sfdcdpd_Expected_Value__c,
                   sfdcdpd_Sigma_Distance__c, sfdcdpd_Status__c
            FROM sfdcdpd_Alert_History__c
            WHERE sfdcdpd_Resource_Type__c = 'Ingestion'
        ];
        Assert.areEqual(1, alerts.size(), 'Alert should fire for 5000 credits vs 500 avg');
        Assert.areEqual('New', alerts[0].sfdcdpd_Status__c);
        Assert.isTrue(alerts[0].sfdcdpd_Sigma_Distance__c > 2, 'Sigma distance should exceed threshold');
    }

    @IsTest
    static void testHardLimitBreach() {
        sfdcdpd_Credit_Usage__c limitSnapshot = new sfdcdpd_Credit_Usage__c(
            sfdcdpd_Timestamp__c = DateTime.now(),
            sfdcdpd_Resource_Type__c = 'Ingestion',
            sfdcdpd_Credits_Consumed__c = 12000,
            sfdcdpd_Job_Name__c = 'Massive Batch'
        );

        Test.startTest();
        sfdcdpd_AnomalyEngine.evaluate(new List<sfdcdpd_Credit_Usage__c>{ limitSnapshot });
        Test.stopTest();

        List<sfdcdpd_Alert_History__c> alerts = [
            SELECT Id FROM sfdcdpd_Alert_History__c WHERE sfdcdpd_Resource_Type__c = 'Ingestion'
        ];
        Assert.areEqual(1, alerts.size(), 'Alert should fire for hard limit breach');
    }

    @IsTest
    static void testNewResourceTypeCreatesBaseline() {
        sfdcdpd_Credit_Usage__c newTypeSnapshot = new sfdcdpd_Credit_Usage__c(
            sfdcdpd_Timestamp__c = DateTime.now(),
            sfdcdpd_Resource_Type__c = 'Activation',
            sfdcdpd_Credits_Consumed__c = 200,
            sfdcdpd_Job_Name__c = 'First Activation'
        );

        Test.startTest();
        sfdcdpd_AnomalyEngine.evaluate(new List<sfdcdpd_Credit_Usage__c>{ newTypeSnapshot });
        Test.stopTest();

        List<sfdcdpd_Usage_Baseline__c> baselines = [
            SELECT Id, sfdcdpd_Avg_Hourly__c, sfdcdpd_Sample_Size__c
            FROM sfdcdpd_Usage_Baseline__c
            WHERE sfdcdpd_Resource_Type__c = 'Activation'
        ];
        Assert.areEqual(1, baselines.size(), 'New baseline should be created');
        Assert.areEqual(200, baselines[0].sfdcdpd_Avg_Hourly__c, 'Initial avg should equal first value');
    }

    @IsTest
    static void testBaselineUpdate() {
        sfdcdpd_Usage_Baseline__c baseline = new sfdcdpd_Usage_Baseline__c(
            sfdcdpd_Resource_Type__c = 'Segment Refresh',
            sfdcdpd_Avg_Hourly__c = 100,
            sfdcdpd_Std_Dev__c = 20,
            sfdcdpd_Sample_Size__c = 50,
            sfdcdpd_Last_Calculated__c = DateTime.now()
        );

        Test.startTest();
        sfdcdpd_AnomalyEngine.updateBaseline(baseline, 120);
        Test.stopTest();

        Assert.isTrue(baseline.sfdcdpd_Avg_Hourly__c > 100,
            'Average should increase after higher-than-average value');
        Assert.areEqual(51, baseline.sfdcdpd_Sample_Size__c, 'Sample size should increment');
    }

    @IsTest
    static void testEmptyInputHandling() {
        Test.startTest();
        sfdcdpd_AnomalyEngine.evaluate(null);
        sfdcdpd_AnomalyEngine.evaluate(new List<sfdcdpd_Credit_Usage__c>());
        Test.stopTest();
        // Should not throw any exceptions
    }

    @IsTest
    static void testRecalculateBaselines() {
        List<sfdcdpd_Credit_Usage__c> historicalData = new List<sfdcdpd_Credit_Usage__c>();
        for (Integer i = 0; i < 24; i++) {
            historicalData.add(new sfdcdpd_Credit_Usage__c(
                sfdcdpd_Timestamp__c = DateTime.now().addHours(-i),
                sfdcdpd_Resource_Type__c = 'Ingestion',
                sfdcdpd_Credits_Consumed__c = 500 + Math.mod(i * 37, 100)
            ));
        }
        insert historicalData;

        Test.startTest();
        sfdcdpd_AnomalyEngine.recalculateBaselines();
        Test.stopTest();

        List<sfdcdpd_Usage_Baseline__c> baselines = [
            SELECT Id, sfdcdpd_Avg_Hourly__c, sfdcdpd_Std_Dev__c, sfdcdpd_Sample_Size__c
            FROM sfdcdpd_Usage_Baseline__c
            WHERE sfdcdpd_Resource_Type__c = 'Ingestion'
        ];
        Assert.areEqual(1, baselines.size(), 'Baseline should exist after recalculation');
        Assert.isTrue(baselines[0].sfdcdpd_Avg_Hourly__c > 0, 'Average should be calculated');
    }
}
