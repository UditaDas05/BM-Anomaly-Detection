/* =========================================================================
   SAS VIYA 4: ANOMALY DETECTION MODEL RETRAINING JOB — SEGMENTED (v3)
   Description: Retraining script handling model training (SVDD, IForest,
                RPCA) across 4 customer segments and Model Manager
                registration (12 ASTOREs total).
                Preprocessing is handled separately by 0_preprocess.sas,
                which must be run first to produce Public.SAS_AD_FEATURES_PREP.

   Changes from v2:
     - Removed the intermediate SAS_AD_FEATURES_TRAIN copy step; segmentation
       now reads directly from Public.SAS_AD_FEATURES_PREP (no cutoff filter).
     - Model Manager registration appends a YYYYMMDD run-version suffix to
       every model name (e.g. SVDD_IND_20260318) so subsequent reruns register
       new versions without name-collision errors.

   Segments:
     IND     — IF_CORP=0 AND all new-party flags = 0
     ORG     — IF_CORP=1 AND all new-party flags = 0
     IND_NEW — IF_CORP=0 AND any new-party flag = 1
     ORG_NEW — IF_CORP=1 AND any new-party flag = 1

   New-Party Flags (OR condition):
     IS_NEW_BY_TENURE, IS_INSUFFICIENT_HISTORY
   ========================================================================= */

/* -------------------------------------------------------------------------
   STEP 0: Environment Setup & Hardcoded Input Variables
   ------------------------------------------------------------------------- */
cas mycas;
caslib _all_ assign;
libname mycas cas caslib="CASUSER";
libname public cas caslib="Public";
libname sasad cas caslib="SASAD";

%global interval_inputs binary_inputs;

/* --- interval_inputs: unchanged from v1 --- */
%let interval_inputs =
    LOG_AMT_CREDIT_3M LOG_AMT_DEBIT_3M LOG_AVG_AMT_MONTHLY_CREDIT_3M LOG_AVG_AMT_MONTHLY_DEBIT_3M
    LOG_AVG_CNT_MONTHLY_CREDIT_3M LOG_AVG_TXN_AMOUNT_6M LOG_LARGEST_CREDIT_AMOUNT_6M
    LOG_LARGEST_DEBIT_AMOUNT_6M LOG_TOTAL_CREDITS_AMOUNT_1M LOG_TOTAL_CREDITS_AMOUNT_6M
    LOG_TOTAL_DEBITS_AMOUNT_1M LOG_TOTAL_DEBITS_AMOUNT_6M LOG_TXN_AMOUNT_STDDEV_6M
    STD_ACCOUNT_TENURE_MONTHS STD_ACTIVE_MONTHS_COUNT STD_AVG_CNT_MONTHLY_DEBIT_3M
    STD_CHNL_BRNCH_VARIANCE_3M_APPRO STD_CNTRPRTY_DIV_SCORE_3M_APPROX STD_CONCENTRATION_BURST_RATIO_3M
    STD_CONSECUTIVE_DORMANT_MONTHS STD_CREDIT_DEBIT_RATIO_6M STD_DISTINCT_ACCOUNTS_USED_6M_AP
    STD_DISTINCT_PRODUCT_TYPES_6M_AP STD_FLOW_THROUGH_RATIO_1M STD_GEO_CROSS_BORDER_RATIO_3M
    STD_IMP_BASELINE_MEAN_TOTAL_FLOW STD_IMP_BASELINE_MEAN_TXN_COUNT STD_IMP_BASELINE_STDDEV_TXN_COUN
    STD_IMP_CNT_CREDIT_B_PARTY_M1 STD_IMP_CNT_CREDIT_B_PARTY_M2 STD_IMP_CNT_DEBIT_B_PARTY_M1
    STD_IMP_CNT_DEBIT_B_PARTY_M2 STD_IMP_CURRENT_MONTH_TOTAL_FLOW STD_IMP_CURRENT_MONTH_TXN_COUNT
    STD_IMP_DORMANCY_BREACH_MAGNITUD STD_IMP_MAX_CREDIT_TO_MEAN_RATIO STD_IMP_MAX_DEBIT_TO_MEAN_RATIO
    STD_IMP_NUM_ACC_PARTY STD_IMP_NUM_CC STD_IMP_NUM_CORE STD_IMP_NUM_PRODUCTS STD_IMP_PARTY_AGE
    STD_IMP_ROUND_AMOUNT_RATIO_6M STD_IMP_RTO_CREDIT_AMT_1M_2M STD_IMP_RTO_DEBIT_AMT_1M_2M
    STD_IMP_WEEKEND_RATIO_6M STD_IMP_Z_SCORE_CREDITS_AMOUNT STD_IMP_Z_SCORE_DEBITS_AMOUNT
    STD_IMP_Z_SCORE_TOTAL_FLOW STD_IMP_Z_SCORE_TXN_COUNT STD_NUM_CREDIT_1M STD_NUM_CREDIT_3M
    STD_NUM_DEBIT_1M STD_NUM_DEBIT_3M STD_PARTY_RISK_RATING STD_PCT_CASH_CREDIT_1M_M3
    STD_ROUND_AMOUNT_TXN_COUNT_6M STD_RTO_AMT_CASH_DEPOSIT_CREDIT_ STD_RTO_AMT_CASH_WITHDRAWAL_DEBI
    STD_RTO_AVG_CREDIT_AMT_1M_3M STD_RTO_AVG_DEBIT_AMT_1M_3M STD_RTO_CASH_CNT_CREDIT_3M
    STD_RTO_CASH_CREDIT_3M STD_RTO_CREDIT_AMT_Q1_Q2 STD_RTO_CREDIT_CNT_Q1_Q2 STD_RTO_DEBIT_AMT_Q1_Q2
    STD_RTO_DEBIT_CNT_Q1_Q2 STD_RTO_DEBIT_CREDIT_1M STD_RTO_DEBIT_CREDIT_3M STD_RTO_WIRE_CREDIT_1M_M3
    STD_RTO_WIRE_CREDIT_TOTAL_CREDIT STD_RTO_WIRE_DEBIT_1M_M3 STD_RTO_WIRE_DEBIT_TOTAL_DEBIT_1
    STD_TOTAL_MONTHS_OBSERVED STD_TRANSACTIONS_COUNT_1M STD_TRANSACTIONS_COUNT_3M
    STD_TRANSACTIONS_COUNT_6M STD_TXN_DENSITY_SCORE_1M STD_TXN_FREQUENCY_ACCELERATION_R
    STD_VELOCITY_ACCELERATION_RATIO STD_WEEKEND_TXN_COUNT_6M;

/* --- binary_inputs: M_* (28 missingness flags) and IS_NEW_* / IS_INSUFFICIENT_HISTORY (3 flags) REMOVED ---
       Retained: genuine behavioural binary flags only */
%let binary_inputs =
    FLAG_DORMANCY_BREAKER FLAG_JUMBO_CREDIT FLAG_JUMBO_DEBIT
    IF_ACCOUNT_ACTIVE_1M IF_ACTIVE_FROM_DORMANT_1M IF_CORP
    IF_NEW_1M IF_NEW_1W IF_NEW_3M IF_PEP IF_PEP_B_PARTY
    IMP_FLAG_EXTREME_FLOW_SPIKE IMP_FLAG_EXTREME_TXN_SPIKE
    IMP_IF_TOT_CASH_DEP_ABV_THRSHLD_;


/* -------------------------------------------------------------------------
   MACRO 2: TRAIN SVDD
   New parameter: segment=  (e.g., IND | ORG | IND_NEW | ORG_NEW)
   ASTORE naming convention: svdd_<segment>_ast
   ------------------------------------------------------------------------- */
%macro train_svdd(in_caslib=, in_table=, out_caslib=, segment=);
    %let seg_lc = %lowcase(&segment.);
    %let ast_name  = svdd_&seg_lc._ast;
    %let scored_nm = svdd_&seg_lc._train_scored;

    %put NOTE: === Starting SVDD Training — Segment: &segment. ===;
    %let syscc = 0;

    proc casutil;
        droptable casdata="&ast_name."  incaslib="&out_caslib." quiet;
        droptable casdata="&scored_nm." incaslib="&out_caslib." quiet;
    quit;

    proc svdd data=&in_caslib..&in_table. standardize;
        id PARTY_NUMBER OBSERVATION_DATE;
        input &interval_inputs. / level=interval;
        kernel rbf / bw=10.0;
        solver stochs / stol=0.001 maxiter=1000 maxtime=3600 maxsv=3500 nsamp=200 seed=12345;
        savestate rstore=&out_caslib..&ast_name.;
    run;

    %if &syscc. > 4 %then %do;
        %put ERROR: SVDD Training failed for segment &segment..;
        %abort;
    %end;

    proc casutil;
        promote casdata="&ast_name." incaslib="&out_caslib." outcaslib="&out_caslib.";
        save    casdata="&ast_name." incaslib="&out_caslib." outcaslib="&out_caslib." replace;
    quit;

    proc astore;
        score rstore=&out_caslib..&ast_name.
              data=&in_caslib..&in_table.
              out=casuser.&scored_nm.
              copyvars=(_ALL_);
    quit;

    proc casutil;
        promote casdata="&scored_nm." incaslib="casuser" outcaslib="&out_caslib.";
    quit;
%mend train_svdd;


/* -------------------------------------------------------------------------
   MACRO 3: TRAIN ISOLATION FOREST
   New parameter: segment=  (e.g., IND | ORG | IND_NEW | ORG_NEW)
   ASTORE naming convention: iforest_<segment>_ast
   ------------------------------------------------------------------------- */
%macro train_iforest(in_caslib=, in_table=, out_caslib=, segment=);
    %let seg_lc    = %lowcase(&segment.);
    %let ast_name  = iforest_&seg_lc._ast;
    %let scored_nm = iforest_&seg_lc._train_scored;
    %let raw_nm    = iforest_&seg_lc._scored_raw;

    %put NOTE: === Starting Isolation Forest Training — Segment: &segment. ===;
    %let syscc = 0;

    proc casutil;
        droptable casdata="&ast_name."  incaslib="&out_caslib." quiet;
        droptable casdata="&scored_nm." incaslib="&out_caslib." quiet;
        droptable casdata="&raw_nm."    incaslib="casuser"      quiet;
    quit;

    proc forest data=&in_caslib..&in_table.
                maxdepth=9 ntrees=300 seed=12345 isolation(samplen=2048);
        input &interval_inputs. / level=interval;
        input &binary_inputs.   / level=interval;
        savestate rstore=&out_caslib..&ast_name.;
        output out=casuser.&raw_nm. copyvars=(_ALL_);
    run;

    %if &syscc. > 4 %then %do;
        %put ERROR: IForest Training failed for segment &segment..;
        %abort;
    %end;

    proc casutil;
        promote casdata="&ast_name." incaslib="&out_caslib." outcaslib="&out_caslib.";
        save    casdata="&ast_name." incaslib="&out_caslib." outcaslib="&out_caslib." replace;
    quit;

    /* Native distributed CAS percentile — 98th pct threshold */
    proc cas;
        percentile.percentile result=res /
            table={caslib="casuser", name="&raw_nm."},
            inputs={"_Anomaly_"},
            values={98};
        thresh = res.Percentile[1, 'Value'];
        symputx("if_dyn_threshold_&seg_lc.", thresh);
    quit;

    data casuser.&scored_nm.;
        set casuser.&raw_nm.;
        if _Anomaly_ >= &&if_dyn_threshold_&seg_lc.. then _IFSCORE_ = 1;
        else _IFSCORE_ = -1;
    run;

    proc casutil;
        promote  casdata="&scored_nm." incaslib="casuser" outcaslib="&out_caslib.";
        droptable casdata="&raw_nm."   incaslib="casuser" quiet;
    quit;
%mend train_iforest;


/* -------------------------------------------------------------------------
   MACRO 4: TRAIN RPCA
   New parameter: segment=  (e.g., IND | ORG | IND_NEW | ORG_NEW)
   ASTORE naming convention: rpca_<segment>_ast
   ------------------------------------------------------------------------- */
%macro train_rpca(in_caslib=, in_table=, out_caslib=, segment=);
    %let seg_lc    = %lowcase(&segment.);
    %let ast_name  = rpca_&seg_lc._ast;
    %let scored_nm = rpca_&seg_lc._train_scored;
    %let sparse_nm = rpca_&seg_lc._sparse;
    %let raw_nm    = rpca_&seg_lc._scored_raw;

    %put NOTE: === Starting RPCA Training — Segment: &segment. ===;
    %let syscc = 0;

    proc casutil;
        droptable casdata="&ast_name."  incaslib="&out_caslib." quiet;
        droptable casdata="&scored_nm." incaslib="&out_caslib." quiet;
        droptable casdata="&sparse_nm." incaslib="casuser"      quiet;
        droptable casdata="&raw_nm."    incaslib="casuser"      quiet;
    quit;

    proc rpca data=&in_caslib..&in_table.
              method=ALM decomp=PCA
              scale center
              outsparse=casuser.&sparse_nm.;
        id PARTY_NUMBER OBSERVATION_DATE;
        input &interval_inputs.;
        anomalydetection method=R4S;
        savestate rstore=&out_caslib..&ast_name.;
    run;

    %if &syscc. > 4 %then %do;
        %put ERROR: RPCA Training failed for segment &segment..;
        %abort;
    %end;

    proc casutil;
        promote casdata="&ast_name." incaslib="&out_caslib." outcaslib="&out_caslib.";
        save    casdata="&ast_name." incaslib="&out_caslib." outcaslib="&out_caslib." replace;
    quit;

    /* Compute Frobenius-norm anomaly score from sparse matrix */
    data casuser.&raw_nm.;
        set casuser.&sparse_nm.;
        _Anomaly_ = 0;
        array sparse_vars[*] _numeric_;
        do i = 1 to dim(sparse_vars);
            if upcase(vname(sparse_vars[i])) not in
               ('PARTY_NUMBER', 'OBSERVATION_DATE', '_ANOMALY_') then do;
                _Anomaly_ = _Anomaly_ + (sparse_vars[i]**2);
            end;
        end;
        _Anomaly_ = sqrt(_Anomaly_);
        drop i;
    run;

    /* Native distributed CAS percentile — 98th pct threshold */
    proc cas;
        percentile.percentile result=res /
            table={caslib="casuser", name="&raw_nm."},
            inputs={"_Anomaly_"},
            values={98};
        thresh = res.Percentile[1, 'Value'];
        symputx("rpca_dyn_threshold_&seg_lc.", thresh);
    quit;

    data casuser.&scored_nm.;
        set casuser.&raw_nm.;
        if _Anomaly_ >= &&rpca_dyn_threshold_&seg_lc.. then _RPCA_SCORE_ = 1;
        else _RPCA_SCORE_ = -1;
    run;

    proc casutil;
        promote  casdata="&scored_nm." incaslib="casuser" outcaslib="&out_caslib.";
        droptable casdata="&sparse_nm." incaslib="casuser" quiet;
        droptable casdata="&raw_nm."    incaslib="casuser" quiet;
    quit;
%mend train_rpca;


/* -------------------------------------------------------------------------
   MACRO 5: REGISTER TO SAS MODEL MANAGER (Corrected)
   ------------------------------------------------------------------------- */
%macro register_to_model_manager(project_name=, model_name=, model_desc=, astore_table=);

    /* Use superq to prevent tokenization issues with spaces in macro execution */
    %let project_name = %sysfunc(dequote(%superq(project_name)));
    %put NOTE: Registering &model_name. to Model Manager Project: &project_name.;

    /* FIX: Force projID to the Global Symbol Table so the Model Manager 
            API macro overwrites the variable we are actually reading. */
    %global projID;
    %let projID = ;

    %mm_get_project_id(
        projectnm=&project_name.,
        idvar=projID
    );

    /* Check against the global variable safely */
    %if "%trim(&projID.)" = "" %then %do;
        %put ERROR: ========================================================;
        %put ERROR: The SAS Model Manager project "&project_name." does NOT exist.;
        %put ERROR: Skipping Model Manager Registration for &model_name..;
        %put ERROR: ========================================================;
        %return;
    %end;

    %mm_import_astore_model(
        locationID=&projID.,
        isFolder=N,
        modelName=&model_name.,
        modelDesc=&model_desc.,
        rstore=&astore_table.
    );
%mend register_to_model_manager;


/* =========================================================================
   MASTER EXECUTION JOB
   ========================================================================= */
%macro run_retraining;

    /* Configuration */
    %let mm_project_name = Anomaly Detection - Meethaq;

    /* Run-version stamp (YYYYMMDD) appended to every registered model name
       so each run produces uniquely-named versions in Model Manager and
       avoids name-collision errors on reruns.                              */
    %let run_version = %sysfunc(putn(%sysfunc(today()), yymmddn8.));
    %put NOTE: Run version: &run_version.;

    /* --------------------------------------------------------------------- */
    %put NOTE: ============================================================;
    %put NOTE: 2. SPLITTING INTO FOUR SEGMENTS;
    %put NOTE:    Source: Public.SAS_AD_FEATURES_PREP (full dataset,;
    %put NOTE:    no date-cutoff filter — produced by 0_preprocess.sas).;
    %put NOTE:    IND     — IF_CORP=0 AND all new-party flags = 0;
    %put NOTE:    ORG     — IF_CORP=1 AND all new-party flags = 0;
    %put NOTE:    IND_NEW — IF_CORP=0 AND any new-party flag = 1;
    %put NOTE:    ORG_NEW — IF_CORP=1 AND any new-party flag = 1;
    %put NOTE: ;
    %put NOTE:    New-Party Flags (OR): IS_NEW_BY_TENURE,;
    %put NOTE:                          IS_INSUFFICIENT_HISTORY;
    %put NOTE: ============================================================;

    data casuser.TRAIN_IND
         casuser.TRAIN_ORG
         casuser.TRAIN_IND_NEW
         casuser.TRAIN_ORG_NEW;
        set Public.SAS_AD_FEATURES_PREP;
        
        /* Create composite new-party flag using OR condition */
        _IS_NEW_PARTY_ = (IS_NEW_BY_TENURE = 1 
                          or IS_INSUFFICIENT_HISTORY = 1);
        
        /* Segment assignment based on IF_CORP and new-party status */
        if      IF_CORP = 0 and _IS_NEW_PARTY_ = 0 then output casuser.TRAIN_IND;
        else if IF_CORP = 1 and _IS_NEW_PARTY_ = 0 then output casuser.TRAIN_ORG;
        else if IF_CORP = 0 and _IS_NEW_PARTY_ = 1 then output casuser.TRAIN_IND_NEW;
        else if IF_CORP = 1 and _IS_NEW_PARTY_ = 1 then output casuser.TRAIN_ORG_NEW;
        
        drop _IS_NEW_PARTY_;
    run;

    /* --------------------------------------------------------------------- */
    %put NOTE: ============================================================;
    %put NOTE: 3. TRAINING MODELS — 3 algorithms x 4 segments = 12 ASTOREs;
    %put NOTE: ============================================================;

    /* ---- IND: Established Individual ---- */
    %put NOTE: --- Segment IND ---; 
    %train_svdd   (in_caslib=casuser, in_table=TRAIN_IND, out_caslib=Public, segment=IND);
    %train_iforest(in_caslib=casuser, in_table=TRAIN_IND, out_caslib=Public, segment=IND);
    %train_rpca   (in_caslib=casuser, in_table=TRAIN_IND, out_caslib=Public, segment=IND);

    /* ---- ORG: Established Corporate ---- */
    %put NOTE: --- Segment ORG ---;
    %train_svdd   (in_caslib=casuser, in_table=TRAIN_ORG, out_caslib=Public, segment=ORG);
    %train_iforest(in_caslib=casuser, in_table=TRAIN_ORG, out_caslib=Public, segment=ORG);
    %train_rpca   (in_caslib=casuser, in_table=TRAIN_ORG, out_caslib=Public, segment=ORG);

    /* ---- IND_NEW: New / Thin-file Individual ---- */
    %put NOTE: --- Segment IND_NEW ---;
    %train_svdd   (in_caslib=casuser, in_table=TRAIN_IND_NEW, out_caslib=Public, segment=IND_NEW);
    %train_iforest(in_caslib=casuser, in_table=TRAIN_IND_NEW, out_caslib=Public, segment=IND_NEW);
    %train_rpca   (in_caslib=casuser, in_table=TRAIN_IND_NEW, out_caslib=Public, segment=IND_NEW);

    /* ---- ORG_NEW: New / Thin-file Corporate ---- */
    %put NOTE: --- Segment ORG_NEW ---;
    %train_svdd   (in_caslib=casuser, in_table=TRAIN_ORG_NEW, out_caslib=Public, segment=ORG_NEW);
    %train_iforest(in_caslib=casuser, in_table=TRAIN_ORG_NEW, out_caslib=Public, segment=ORG_NEW);
    %train_rpca   (in_caslib=casuser, in_table=TRAIN_ORG_NEW, out_caslib=Public, segment=ORG_NEW);

    /* --------------------------------------------------------------------- */
    %put NOTE: ============================================================;
    %put NOTE: 4. REGISTERING ALL 12 MODELS TO SAS MODEL MANAGER;
    %put NOTE:    Model names include run-version suffix (&run_version.);
    %put NOTE:    to avoid name-collision errors on subsequent reruns.;
    %put NOTE: ============================================================;

    /* ---- IND ---- */
    %register_to_model_manager(
        project_name=&mm_project_name.,
        model_name=SVDD_IND_&run_version.,
        model_desc=%str(SVDD - Established Individual),
        astore_table=Public.svdd_ind_ast
    );
    %register_to_model_manager(
        project_name=&mm_project_name.,
        model_name=IFOREST_IND_&run_version.,
        model_desc=%str(Isolation Forest - Established Individual),
        astore_table=Public.iforest_ind_ast
    );
    %register_to_model_manager(
        project_name=&mm_project_name.,
        model_name=RPCA_IND_&run_version.,
        model_desc=%str(RPCA - Established Individual),
        astore_table=Public.rpca_ind_ast
    );

    /* ---- ORG ---- */
    %register_to_model_manager(
        project_name=&mm_project_name.,
        model_name=SVDD_ORG_&run_version.,
        model_desc=%str(SVDD - Established Corporate),
        astore_table=Public.svdd_org_ast
    );
    %register_to_model_manager(
        project_name=&mm_project_name.,
        model_name=IFOREST_ORG_&run_version.,
        model_desc=%str(Isolation Forest - Established Corporate),
        astore_table=Public.iforest_org_ast
    );
    %register_to_model_manager(
        project_name=&mm_project_name.,
        model_name=RPCA_ORG_&run_version.,
        model_desc=%str(RPCA - Established Corporate),
        astore_table=Public.rpca_org_ast
    );

    /* ---- IND_NEW ---- */
    %register_to_model_manager(
        project_name=&mm_project_name.,
        model_name=SVDD_IND_NEW_&run_version.,
        model_desc=%str(SVDD - New/Thin-file Individual),
        astore_table=Public.svdd_ind_new_ast
    );
    %register_to_model_manager(
        project_name=&mm_project_name.,
        model_name=IFOREST_IND_NEW_&run_version.,
        model_desc=%str(Isolation Forest - New/Thin-file Individual),
        astore_table=Public.iforest_ind_new_ast
    );
    %register_to_model_manager(
        project_name=&mm_project_name.,
        model_name=RPCA_IND_NEW_&run_version.,
        model_desc=%str(RPCA - New/Thin-file Individual),
        astore_table=Public.rpca_ind_new_ast
    );

    /* ---- ORG_NEW ---- */
    %register_to_model_manager(
        project_name=&mm_project_name.,
        model_name=SVDD_ORG_NEW_&run_version.,
        model_desc=%str(SVDD - New/Thin-file Corporate),
        astore_table=Public.svdd_org_new_ast
    );
    %register_to_model_manager(
        project_name=&mm_project_name.,
        model_name=IFOREST_ORG_NEW_&run_version.,
        model_desc=%str(Isolation Forest - New/Thin-file Corporate),
        astore_table=Public.iforest_org_new_ast
    );
    %register_to_model_manager(
        project_name=&mm_project_name.,
        model_name=RPCA_ORG_NEW_&run_version.,
        model_desc=%str(RPCA - New/Thin-file Corporate),
        astore_table=Public.rpca_org_new_ast
    );

    %put NOTE: ============================================================;
    %put NOTE: SAVING STATIC RPCA THRESHOLDS TO PUBLIC CASLIB;
    %put NOTE: ============================================================;

    /* Ensure reruns are idempotent by removing any previously promoted target */
    proc casutil;
        droptable casdata="RPCA_THRESHOLDS" incaslib="public" quiet;
    quit;

    data casuser.RPCA_THRESHOLDS;
        length segment $10 threshold_value 8;
        segment = 'ind';     threshold_value = &rpca_dyn_threshold_ind.;     output;
        segment = 'org';     threshold_value = &rpca_dyn_threshold_org.;     output;
        segment = 'ind_new'; threshold_value = &rpca_dyn_threshold_ind_new.; output;
        segment = 'org_new'; threshold_value = &rpca_dyn_threshold_org_new.; output;
    run;

    proc casutil;
        promote  casdata="RPCA_THRESHOLDS" incaslib="casuser" outcaslib="public";
        save     casdata="RPCA_THRESHOLDS" incaslib="public"  outcaslib="public" replace;
    quit;

    %put NOTE: ============================================================;
    %put NOTE: 5. CLEANUP & COMPLETION;
    %put NOTE: ============================================================;
    
    /* Clean up transient training tables from CASUSER to free memory */
    proc casutil;
        droptable casdata="TRAIN_IND"     incaslib="casuser" quiet;
        droptable casdata="TRAIN_ORG"     incaslib="casuser" quiet;
        droptable casdata="TRAIN_IND_NEW" incaslib="casuser" quiet;
        droptable casdata="TRAIN_ORG_NEW" incaslib="casuser" quiet;
        droptable casdata="RPCA_THRESHOLDS" incaslib="casuser" quiet;
    quit;

    %put NOTE: RETRAINING JOB COMPLETED SUCCESSFULLY;

%mend run_retraining;

/* =========================================================================
   EXECUTE MASTER JOB & TERMINATE SESSION
   ========================================================================= */
%run_retraining;

/* Gracefully terminate the CAS session to release distributed worker resources */
cas mycas terminate;