/**
 * Unit tests for OnboardingEmailService: emails go to each task's owner
 * (Assigned_To__c), and are grouped into one email per recipient.
 */
@isTest
private class OnboardingEmailServiceTest {

    /**
     * A new hire whose 3 tasks all belong to the same user produces ONE email
     * listing all 3 tasks, not 3 emails.
     */
    @isTest
    static void testTasksForSameOwnerAreGroupedIntoOneEmail() {
        // No Default Assignees and Manager = running user, so every task
        // resolves to the running user.
        OnboardingTestDataFactory.createTemplateWithTasks('Engineering');
        Employee__c emp = OnboardingTestDataFactory.buildEmployee('Engineering', Date.today().addDays(7));

        Test.startTest();
        OnboardingEmailService.sentEmails.clear();
        insert emp;
        Test.stopTest();

        System.assertEquals(1, OnboardingEmailService.sentEmails.size(), 'One email per recipient');
        Messaging.SingleEmailMessage mail = OnboardingEmailService.sentEmails[0];
        System.assertEquals(UserInfo.getUserId(), mail.getTargetObjectId());
        System.assert(mail.getSubject().contains('(3)'), 'Subject should show the task count');
        System.assert(mail.getPlainTextBody().contains('Provision Laptop'));
        System.assert(mail.getPlainTextBody().contains('1:1 With Manager'));
        System.assert(mail.getPlainTextBody().contains('Send Welcome Email'));
    }

    /**
     * Tasks owned by HR, IT and the Manager go to those three people, one email
     * each, and two new hires created together still give one email per owner.
     */
    @isTest
    static void testEachOwnerGetsOneEmailAcrossEmployees() {
        User manager = OnboardingTestDataFactory.createTaskOwnerUser('Manager');
        User itAdmin = OnboardingTestDataFactory.createTaskOwnerUser('ITAdmin');
        Onboarding_Template__c tmpl = OnboardingTestDataFactory.createTemplateWithTasks('Engineering');
        Template_Task__c laptop = OnboardingTestDataFactory.getTemplateTask(tmpl.Id, 'Provision Laptop');
        laptop.Default_Assignee__c = itAdmin.Id;
        update laptop;

        List<Employee__c> hires = new List<Employee__c>();
        for (Integer i = 0; i < 2; i++) {
            Employee__c emp = OnboardingTestDataFactory.buildEmployee('Engineering', Date.today().addDays(7));
            emp.Manager__c = manager.Id;
            hires.add(emp);
        }

        Test.startTest();
        OnboardingEmailService.sentEmails.clear();
        insert hires;
        Test.stopTest();

        Map<Id, Messaging.SingleEmailMessage> byRecipient = new Map<Id, Messaging.SingleEmailMessage>();
        for (Messaging.SingleEmailMessage m : OnboardingEmailService.sentEmails) {
            byRecipient.put(m.getTargetObjectId(), m);
        }
        System.assertEquals(3, OnboardingEmailService.sentEmails.size(), '6 tasks, 3 owners -> 3 emails');
        System.assertEquals(new Set<Id>{ manager.Id, itAdmin.Id, UserInfo.getUserId() }, byRecipient.keySet());
        System.assert(byRecipient.get(itAdmin.Id).getSubject().contains('(2)'),
            'IT gets one email covering both new hires');
        System.assert(!byRecipient.get(itAdmin.Id).getPlainTextBody().contains('1:1 With Manager'),
            'IT should only see its own tasks');
    }

    /**
     * Reminders are grouped per owner the same way.
     */
    @isTest
    static void testReminderEmailsGroupedPerOwner() {
        OnboardingTestDataFactory.createTemplateWithTasks('Engineering');
        Employee__c emp = OnboardingTestDataFactory.buildEmployee('Engineering', Date.today());
        insert emp;

        List<Onboarding_Task__c> tasks = [
            SELECT Id, Name, Task_Type__c, Due_Date__c, Assigned_To__c, Assigned_To__r.Name, Employee__r.Name
            FROM Onboarding_Task__c
            WHERE Employee__c = :emp.Id
        ];

        Test.startTest();
        OnboardingEmailService.sentEmails.clear();
        OnboardingEmailService.sendReminderEmails(tasks);
        Test.stopTest();

        System.assertEquals(1, OnboardingEmailService.sentEmails.size());
        System.assert(OnboardingEmailService.sentEmails[0].getSubject().startsWith('Reminder'));
    }

    /**
     * suppressEmails stops all sending (used by data backfills).
     */
    @isTest
    static void testSuppressEmails() {
        OnboardingTestDataFactory.createTemplateWithTasks('Engineering');
        Employee__c emp = OnboardingTestDataFactory.buildEmployee('Engineering', Date.today());

        Test.startTest();
        OnboardingEmailService.sentEmails.clear();
        OnboardingEmailService.suppressEmails = true;
        insert emp;
        Test.stopTest();

        System.assertEquals(0, OnboardingEmailService.sentEmails.size());
    }

    /**
     * Both email methods return early without error for empty or null input.
     */
    @isTest
    static void testSendEmails_emptyListNoOp() {
        Test.startTest();
        OnboardingEmailService.sendTaskAssignedEmails(new List<Onboarding_Task__c>());
        OnboardingEmailService.sendReminderEmails(new List<Onboarding_Task__c>());
        OnboardingEmailService.sendTaskAssignedEmails(null);
        Test.stopTest();
        System.assertEquals(0, OnboardingEmailService.sentEmails.size());
    }
}
