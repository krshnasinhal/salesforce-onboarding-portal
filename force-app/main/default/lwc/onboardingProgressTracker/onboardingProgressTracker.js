import { LightningElement, api, wire } from 'lwc';
import { refreshApex } from '@salesforce/apex';
import { updateRecord, notifyRecordUpdateAvailable } from 'lightning/uiRecordApi';
import { getRelatedListRecords } from 'lightning/uiRelatedListApi';
import { registerRefreshHandler, unregisterRefreshHandler } from 'lightning/refresh';
import { ShowToastEvent } from 'lightning/platformShowToastEvent';
import getProgress from '@salesforce/apex/OnboardingProgressController.getProgress';
import TASK_ID_FIELD from '@salesforce/schema/Onboarding_Task__c.Id';
import TASK_STATUS_FIELD from '@salesforce/schema/Onboarding_Task__c.Status__c';

const TASK_TYPE_ORDER = ['HR', 'IT', 'Manager', 'Admin'];

/**
 * Onboarding progress tracker for the Employee record page.
 *
 * getProgress is cacheable, so its @wire result is cached and does NOT update
 * on its own when a task changes. The component keeps it fresh in three ways:
 *  1. Refresh View API: registers a refresh handler, so when the page refreshes
 *     (e.g. after a task is saved in the standard edit dialog) it calls refreshApex.
 *  2. Lightning Data Service: watches the Onboarding Tasks related list via
 *     getRelatedListRecords. Inline edits in the related list update the LDS
 *     cache, this wire re-emits, and the component calls refreshApex.
 *  3. Its own "Mark complete" action: updateRecord + refreshApex, then
 *     notifyRecordUpdateAvailable on the Employee, because completing the last
 *     task changes the Employee's Status on the server.
 */
export default class OnboardingProgressTracker extends LightningElement {
    @api recordId; // Employee__c Id, auto-populated on the record page

    progress;
    error;
    savingTaskId;

    wiredProgressResult; // kept so refreshApex can re-run the cached wire
    refreshHandlerId;
    lastTaskSignature;

    connectedCallback() {
        this.refreshHandlerId = registerRefreshHandler(this, this.refreshHandler.bind(this));
    }

    disconnectedCallback() {
        unregisterRefreshHandler(this.refreshHandlerId);
    }

    /** Called by the Refresh View API; must resolve to true when done. */
    refreshHandler() {
        return this.refreshProgress().then(() => true);
    }

    refreshProgress() {
        return this.wiredProgressResult ? refreshApex(this.wiredProgressResult) : Promise.resolve();
    }

    @wire(getProgress, { employeeId: '$recordId' })
    wiredProgress(result) {
        this.wiredProgressResult = result;
        const { data, error } = result;
        if (data) {
            this.progress = data;
            this.error = undefined;
        } else if (error) {
            this.error = this.reduceError(error);
            this.progress = undefined;
        }
    }

    /**
     * Re-emits whenever any of this Employee's tasks changes in the LDS cache
     * (related list inline edit, edit dialog, another component). Compares a
     * signature of the tasks so the first load doesn't trigger a refresh.
     */
    @wire(getRelatedListRecords, {
        parentRecordId: '$recordId',
        relatedListId: 'Onboarding_Tasks__r',
        fields: ['Onboarding_Task__c.Status__c', 'Onboarding_Task__c.Due_Date__c'],
        optionalFields: ['Onboarding_Task__c.Assigned_To__c'],
        pageSize: 200
    })
    wiredRelatedTasks({ data }) {
        if (!data) {
            return;
        }
        const signature = data.records
            .map((r) => {
                const f = r.fields;
                const assignee = f.Assigned_To__c ? f.Assigned_To__c.value : '';
                return `${r.id}:${f.Status__c.value}:${f.Due_Date__c.value}:${assignee}`;
            })
            .sort()
            .join('|');
        if (this.lastTaskSignature !== undefined && signature !== this.lastTaskSignature) {
            this.refreshProgress();
        }
        this.lastTaskSignature = signature;
    }

    handleRefresh() {
        this.refreshProgress();
    }

    async handleMarkComplete(event) {
        const taskId = event.currentTarget.dataset.id;
        this.savingTaskId = taskId;
        try {
            await updateRecord({
                fields: {
                    [TASK_ID_FIELD.fieldApiName]: taskId,
                    [TASK_STATUS_FIELD.fieldApiName]: 'Completed'
                }
            });
            await this.refreshProgress();
            // The task trigger may have changed the Employee's Status (In Progress -> Onboarded).
            await notifyRecordUpdateAvailable([{ recordId: this.recordId }]);
            this.dispatchEvent(
                new ShowToastEvent({ title: 'Task completed', variant: 'success' })
            );
        } catch (e) {
            this.dispatchEvent(
                new ShowToastEvent({
                    title: 'Could not complete task',
                    message: this.reduceError(e),
                    variant: 'error'
                })
            );
        } finally {
            this.savingTaskId = undefined;
        }
    }

    get percentComplete() {
        return this.progress ? this.progress.percentComplete : 0;
    }

    get progressLabel() {
        if (!this.progress) return '';
        return `${this.progress.completedTasks} of ${this.progress.totalTasks} tasks complete`;
    }

    get hasTasks() {
        return this.progress && this.progress.totalTasks > 0;
    }

    get groupedTasks() {
        if (!this.progress || !this.progress.tasks) {
            return [];
        }
        const groups = {};
        for (const task of this.progress.tasks) {
            const type = task.Task_Type__c || 'Other';
            if (!groups[type]) {
                groups[type] = [];
            }
            groups[type].push({
                ...task,
                assignedToName: task.Assigned_To__r ? task.Assigned_To__r.Name : '—',
                isOpen: task.Status__c !== 'Completed',
                isSaving: task.Id === this.savingTaskId,
                badgeClass: this.badgeClassForStatus(task.Status__c)
            });
        }
        const orderedTypes = [
            ...TASK_TYPE_ORDER.filter((t) => groups[t]),
            ...Object.keys(groups).filter((t) => !TASK_TYPE_ORDER.includes(t))
        ];
        return orderedTypes.map((type) => ({
            type,
            tasks: groups[type]
        }));
    }

    badgeClassForStatus(status) {
        switch (status) {
            case 'Completed':
                return 'slds-badge slds-theme_success';
            case 'In Progress':
                return 'slds-badge slds-theme_warning';
            default:
                return 'slds-badge';
        }
    }

    reduceError(error) {
        if (error && error.body) {
            if (error.body.message) {
                return error.body.message;
            }
            const errs = error.body.output && error.body.output.errors;
            if (errs && errs.length) {
                return errs[0].message;
            }
        }
        return 'Unknown error loading onboarding progress.';
    }
}
