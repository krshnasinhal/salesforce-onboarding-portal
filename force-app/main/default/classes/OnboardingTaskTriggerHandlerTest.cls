/**
 * Unit tests for OnboardingTaskTriggerHandler: default task owners for
 * hand-created tasks, and reassignment (email + access move to the new owner).
 */
@isTest
private class OnboardingTaskTriggerHandlerTest {

    /**
     * A task HR creates by hand without an owner gets one: Manager tasks go to
     * the Employee's Manager, other tasks to the user creating them.
     */
    @isTest
    static void testManualTasksGetDefaultOwner() {
        User manager = OnboardingTestDataFactory.createTaskOwnerUser('Manager');
        Employee__c emp = OnboardingTestDataFactory.buildEmployee('Marketing', Date.today().addDays(7));
        emp.Manager__c = manager.Id;
        insert emp; // no Marketing template, so no generated tasks

        Onboarding_Task__c managerTask = new Onboarding_Task__c(
            Name = 'Team lunch', Task_Type__c = 'Manager', Status__c = 'Not Started',
            Due_Date__c = Date.today().addDays(10), Employee__c = emp.Id);
        Onboarding_Task__c hrTask = new Onboarding_Task__c(
            Name = 'Collect ID proof', Task_Type__c = 'HR', Status__c = 'Not Started',
            Due_Date__c = Date.today().addDays(8), Employee__c = emp.Id);

        Test.startTest();
        insert new List<Onboarding_Task__c>{ managerTask, hrTask };
        Test.stopTest();

        Map<String, Onboarding_Task__c> tasks = OnboardingTestDataFactory.tasksByName(emp.Id);
        System.assertEquals(manager.Id, tasks.get('Team lunch').Assigned_To__c);
        System.assertEquals(UserInfo.getUserId(), tasks.get('Collect ID proof').Assigned_To__c);
    }

    /**
     * Reassigning a task emails the new owner and moves Employee access from
     * the old owner to the new one.
     */
    @isTest
    static void testReassignmentEmailsNewOwnerAndMovesAccess() {
        User itAdmin = OnboardingTestDataFactory.createTaskOwnerUser('ITAdmin');
        User itBackup = OnboardingTestDataFactory.createTaskOwnerUser('ITBackup');
        Onboarding_Template__c tmpl = OnboardingTestDataFactory.createTemplateWithTasks('Engineering');
        Template_Task__c laptop = OnboardingTestDataFactory.getTemplateTask(tmpl.Id, 'Provision Laptop');
        laptop.Default_Assignee__c = itAdmin.Id;
        update laptop;

        Employee__c emp = OnboardingTestDataFactory.buildEmployee('Engineering', Date.today().addDays(7));
        insert emp;
        Onboarding_Task__c laptopTask = OnboardingTestDataFactory.tasksByName(emp.Id).get('Provision Laptop');

        Test.startTest();
        OnboardingEmailService.sentEmails.clear();
        laptopTask.Assigned_To__c = itBackup.Id;
        update laptopTask;
        Test.stopTest();

        System.assertEquals(1, OnboardingEmailService.sentEmails.size());
        System.assertEquals(itBackup.Id, OnboardingEmailService.sentEmails[0].getTargetObjectId());

        Set<Id> sharedWith = new Set<Id>();
        for (Employee__Share sh : [
            SELECT UserOrGroupId FROM Employee__Share
            WHERE ParentId = :emp.Id AND RowCause = :EmployeeSharingService.ROW_CAUSE
        ]) {
            sharedWith.add(sh.UserOrGroupId);
        }
        System.assert(sharedWith.contains(itBackup.Id), 'New owner gets access');
        System.assert(!sharedWith.contains(itAdmin.Id), 'Previous owner loses access');
    }
}
