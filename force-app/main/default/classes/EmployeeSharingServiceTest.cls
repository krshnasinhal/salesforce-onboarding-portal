/**
 * Unit tests for EmployeeSharingService and the Private sharing model:
 * Managers and task owners can see only the new hires they are involved with.
 */
@isTest
private class EmployeeSharingServiceTest {

    private static Set<Id> sharedUserIds(Id employeeId) {
        Set<Id> ids = new Set<Id>();
        for (Employee__Share sh : [
            SELECT UserOrGroupId, AccessLevel FROM Employee__Share
            WHERE ParentId = :employeeId AND RowCause = :EmployeeSharingService.ROW_CAUSE
        ]) {
            System.assertEquals('Read', sh.AccessLevel, 'Onboarding shares are read-only');
            ids.add(sh.UserOrGroupId);
        }
        return ids;
    }

    /**
     * The Manager and every task owner get Read access; the record owner
     * (already has full access) does not get an extra share.
     */
    @isTest
    static void testManagerAndTaskOwnersGetReadAccess() {
        User manager = OnboardingTestDataFactory.createTaskOwnerUser('Manager');
        User itAdmin = OnboardingTestDataFactory.createTaskOwnerUser('ITAdmin');
        Onboarding_Template__c tmpl = OnboardingTestDataFactory.createTemplateWithTasks('Engineering');
        Template_Task__c laptop = OnboardingTestDataFactory.getTemplateTask(tmpl.Id, 'Provision Laptop');
        laptop.Default_Assignee__c = itAdmin.Id;
        update laptop;

        Employee__c emp = OnboardingTestDataFactory.buildEmployee('Engineering', Date.today().addDays(7));
        emp.Manager__c = manager.Id;

        Test.startTest();
        insert emp;
        Test.stopTest();

        System.assertEquals(new Set<Id>{ manager.Id, itAdmin.Id }, sharedUserIds(emp.Id));
    }

    /**
     * A Manager can see their own new hire but not someone else's.
     */
    @isTest
    static void testManagerSeesOnlyTheirOwnNewHires() {
        User manager = OnboardingTestDataFactory.createTaskOwnerUser('Manager');
        User otherManager = OnboardingTestDataFactory.createTaskOwnerUser('OtherMgr');
        OnboardingTestDataFactory.createTemplateWithTasks('Engineering');

        Employee__c mine = OnboardingTestDataFactory.buildEmployee('Engineering', Date.today().addDays(7));
        mine.Manager__c = manager.Id;
        Employee__c theirs = OnboardingTestDataFactory.buildEmployee('Engineering', Date.today().addDays(7));
        theirs.Manager__c = otherManager.Id;
        insert new List<Employee__c>{ mine, theirs };

        List<Employee__c> visible;
        List<Onboarding_Task__c> visibleTasks;
        Test.startTest();
        System.runAs(manager) {
            visible = [SELECT Id FROM Employee__c];
            visibleTasks = [SELECT Id, Employee__c FROM Onboarding_Task__c];
        }
        Test.stopTest();

        System.assertEquals(1, visible.size(), 'Manager should see only their own new hire');
        System.assertEquals(mine.Id, visible[0].Id);
        for (Onboarding_Task__c t : visibleTasks) {
            System.assertEquals(mine.Id, t.Employee__c, 'Tasks follow the Employee sharing');
        }
    }

    /**
     * With only Read on the Employee, a Manager can still complete the tasks,
     * and completing the last one rolls the Employee up to Onboarded.
     */
    @isTest
    static void testManagerCanCompleteTasksAndEmployeeRollsUp() {
        User manager = OnboardingTestDataFactory.createTaskOwnerUser('Manager');
        OnboardingTestDataFactory.createTemplateWithTasks('Engineering');
        Employee__c emp = OnboardingTestDataFactory.buildEmployee('Engineering', Date.today().addDays(7));
        emp.Manager__c = manager.Id;
        insert emp;

        Test.startTest();
        System.runAs(manager) {
            List<Onboarding_Task__c> tasks = [SELECT Id FROM Onboarding_Task__c WHERE Employee__c = :emp.Id];
            for (Onboarding_Task__c t : tasks) {
                t.Status__c = 'Completed';
            }
            update tasks;
        }
        Test.stopTest();

        System.assertEquals('Onboarded', [SELECT Status__c FROM Employee__c WHERE Id = :emp.Id].Status__c);
    }

    /**
     * Calling recalculate with nothing to do is a no-op.
     */
    @isTest
    static void testRecalculateEmptyInput() {
        Test.startTest();
        EmployeeSharingService.recalculate(new Set<Id>());
        EmployeeSharingService.recalculate(null);
        Test.stopTest();
        System.assertEquals(0, [SELECT COUNT() FROM Employee__Share WHERE RowCause = :EmployeeSharingService.ROW_CAUSE]);
    }
}
