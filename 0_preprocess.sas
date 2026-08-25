/* =========================================================================
   MACRO: BUILD_DYNAMIC_PREPROCESSING
   DESCRIPTION: Computes static LOG/Missing Indicators, safely handles long 
                variable names by pre-shortening them, explicitly maps outputs 
                to legacy SAS 9 names, and drops all original features.
   ========================================================================= */
/* -------------------------------------------------------------------------
   STEP 0: Environment Setup & Hardcoded Input Variables
   ------------------------------------------------------------------------- */
cas mycas;
caslib _all_ assign;
libname mycas cas caslib="CASUSER" datalimit=all;
libname public cas caslib="Public" datalimit=all;
libname sasad cas caslib="SASAD" datalimit=all;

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
   MACRO 1: PREPROCESSING  (single pass — unchanged from v1)
   ------------------------------------------------------------------------- */
%macro build_dynamic_preprocessing(
    in_caslib=Public,
    in_table=,
    out_caslib=Public,
    out_table=,
    astore_name=PREPROCESS_ASTORE
);

    options validvarname=any noquotelenmax;
    %put NOTE: Starting native CAS dynamic preprocessing for &in_caslib..&in_table;

    proc casutil;
       droptable casdata="&out_table."      incaslib="&out_caslib." quiet;
       droptable casdata="&astore_name."    incaslib="&out_caslib." quiet;
    quit;

    proc cas;
       dataStep.runCode /
          code="
             data &out_caslib.._TEMP_LOG_STEP_(copies=0);
                 set &in_caslib..&in_table.;

                 TMP_BL_STD_TXN = BASELINE_STDDEV_TXN_COUNT;
                 TMP_DORM_MAG   = DORMANCY_BREACH_MAGNITUDE;
                 TMP_CASH_THRSH = IF_TOT_CASH_DEP_ABV_THRSHLD_1W;
                 TMP_CHNL_VAR   = CHNL_BRNCH_VARIANCE_3M_APPROX;
                 TMP_DIST_ACC   = DIST_ACCTS_USED_6M_APPROX;
                 TMP_DIST_PROD  = DIST_PROD_TYPES_6M_APPROX;
                 TMP_RTO_DEP    = RTO_AMT_CASH_DEPOSIT_CREDIT_1M;
                 TMP_RTO_WDL    = RTO_CASH_WDRL_DEBIT_1M;
                 TMP_RTO_WCR    = RTO_WIRE_CRED_TOT_CRED_1M;
                 TMP_RTO_WDB    = RTO_WIRE_DEBIT_TOTAL_DEBIT_1M;
                 TMP_TXN_ACC    = TXN_FREQ_ACCEL_RATIO;

                 array mv_in[*]
                     BASELINE_MEAN_TOTAL_FLOW BASELINE_MEAN_TXN_COUNT BASELINE_STDDEV_TXN_COUNT
                     CNT_CREDIT_B_PARTY_M1 CNT_CREDIT_B_PARTY_M2 CNT_DEBIT_B_PARTY_M1 CNT_DEBIT_B_PARTY_M2
                     CURRENT_MONTH_TOTAL_FLOW CURRENT_MONTH_TXN_COUNT DORMANCY_BREACH_MAGNITUDE
                     FLAG_EXTREME_FLOW_SPIKE FLAG_EXTREME_TXN_SPIKE IF_TOT_CASH_DEP_ABV_THRSHLD_1W
                     MAX_CREDIT_TO_MEAN_RATIO MAX_DEBIT_TO_MEAN_RATIO NUM_ACC_PARTY NUM_CC
                     NUM_CORE NUM_PRODUCTS PARTY_AGE ROUND_AMOUNT_RATIO_6M RTO_CREDIT_AMT_1M_2M
                     RTO_DEBIT_AMT_1M_2M WEEKEND_RATIO_6M Z_SCORE_CREDITS_AMOUNT
                     Z_SCORE_DEBITS_AMOUNT Z_SCORE_TOTAL_FLOW Z_SCORE_TXN_COUNT;

                 array mv_out[*]
                     M_BASELINE_MEAN_TOTAL_FLOW M_BASELINE_MEAN_TXN_COUNT M_BASELINE_STDDEV_TXN_COUNT
                     M_CNT_CREDIT_B_PARTY_M1 M_CNT_CREDIT_B_PARTY_M2 M_CNT_DEBIT_B_PARTY_M1 M_CNT_DEBIT_B_PARTY_M2
                     M_CURRENT_MONTH_TOTAL_FLOW M_CURRENT_MONTH_TXN_COUNT M_DORMANCY_BREACH_MAGNITUDE
                     M_FLAG_EXTREME_FLOW_SPIKE M_FLAG_EXTREME_TXN_SPIKE M_IF_TOT_CASH_DEP_ABV_THRSHLD_1W
                     M_MAX_CREDIT_TO_MEAN_RATIO M_MAX_DEBIT_TO_MEAN_RATIO M_NUM_ACC_PARTY M_NUM_CC
                     M_NUM_CORE M_NUM_PRODUCTS M_PARTY_AGE M_ROUND_AMOUNT_RATIO_6M M_RTO_CREDIT_AMT_1M_2M
                     M_RTO_DEBIT_AMT_1M_2M M_WEEKEND_RATIO_6M M_Z_SCORE_CREDITS_AMOUNT
                     M_Z_SCORE_DEBITS_AMOUNT M_Z_SCORE_TOTAL_FLOW M_Z_SCORE_TXN_COUNT;

                 do i = 1 to dim(mv_in);
                     if missing(mv_in[i]) then mv_out[i] = 1; else mv_out[i] = 0;
                 end;

                 array log_in[*]
                     AMT_CREDIT_3M AMT_DEBIT_3M AVG_AMT_MONTHLY_CREDIT_3M
                     AVG_AMT_MONTHLY_DEBIT_3M AVG_CNT_MONTHLY_CREDIT_3M
                     AVG_TXN_AMOUNT_6M LARGEST_CREDIT_AMOUNT_6M
                     LARGEST_DEBIT_AMOUNT_6M TOTAL_CREDITS_AMOUNT_1M
                     TOTAL_CREDITS_AMOUNT_6M TOTAL_DEBITS_AMOUNT_1M
                     TOTAL_DEBITS_AMOUNT_6M TXN_AMOUNT_STDDEV_6M;

                 array log_out[*]
                     LOG_AMT_CREDIT_3M LOG_AMT_DEBIT_3M LOG_AVG_AMT_MONTHLY_CREDIT_3M
                     LOG_AVG_AMT_MONTHLY_DEBIT_3M LOG_AVG_CNT_MONTHLY_CREDIT_3M
                     LOG_AVG_TXN_AMOUNT_6M LOG_LARGEST_CREDIT_AMOUNT_6M
                     LOG_LARGEST_DEBIT_AMOUNT_6M LOG_TOTAL_CREDITS_AMOUNT_1M
                     LOG_TOTAL_CREDITS_AMOUNT_6M LOG_TOTAL_DEBITS_AMOUNT_1M
                     LOG_TOTAL_DEBITS_AMOUNT_6M LOG_TXN_AMOUNT_STDDEV_6M;

                 do j = 1 to dim(log_in);
                     if missing(log_in[j]) or (log_in[j] + 1 <= 0) then log_out[j] = .;
                     else log_out[j] = log(log_in[j] + 1);
                 end;

                 drop i j;
             run;
          ";

       loadactionset / actionSet="dataPreprocess";
       dataPreprocess.transform /
          table={caslib="&out_caslib.", name="_TEMP_LOG_STEP_"}
          copyAllVars=true
          requestPackages={
             {name="STD_IMP", impute={method="VALUE", valuesNumeric={0}}, function={method="STANDARDIZE"},
              inputs={"BASELINE_MEAN_TOTAL_FLOW", "BASELINE_MEAN_TXN_COUNT", "TMP_BL_STD_TXN",
                      "CNT_CREDIT_B_PARTY_M1", "CNT_CREDIT_B_PARTY_M2", "CNT_DEBIT_B_PARTY_M1",
                      "CNT_DEBIT_B_PARTY_M2", "CURRENT_MONTH_TOTAL_FLOW", "CURRENT_MONTH_TXN_COUNT",
                      "TMP_DORM_MAG", "MAX_CREDIT_TO_MEAN_RATIO", "MAX_DEBIT_TO_MEAN_RATIO",
                      "NUM_ACC_PARTY", "NUM_CC", "NUM_CORE", "NUM_PRODUCTS", "ROUND_AMOUNT_RATIO_6M",
                      "RTO_CREDIT_AMT_1M_2M", "RTO_DEBIT_AMT_1M_2M", "WEEKEND_RATIO_6M",
                      "Z_SCORE_CREDITS_AMOUNT", "Z_SCORE_DEBITS_AMOUNT", "Z_SCORE_TOTAL_FLOW", "Z_SCORE_TXN_COUNT"}
             },
             {name="IMP", impute={method="VALUE", valuesNumeric={0}},
              inputs={"FLAG_EXTREME_FLOW_SPIKE", "FLAG_EXTREME_TXN_SPIKE", "TMP_CASH_THRSH"}
             },
             {name="TMP_AGE", impute={method="MEDIAN"}, function={method="STANDARDIZE"}, inputs={"PARTY_AGE"}},
             {name="STD", function={method="STANDARDIZE"},
              inputs={"ACCOUNT_TENURE_MONTHS", "ACTIVE_MONTHS_COUNT", "AVG_CNT_MONTHLY_DEBIT_3M",
                      "TMP_CHNL_VAR", "CNTRPRTY_DIV_SCORE_3M_APPROX",
                      "CONCENTRATION_BURST_RATIO_3M", "CONSECUTIVE_DORMANT_MONTHS", "CREDIT_DEBIT_RATIO_6M",
                      "TMP_DIST_ACC", "TMP_DIST_PROD",
                      "FLOW_THROUGH_RATIO_1M", "GEO_CROSS_BORDER_RATIO_3M", "NUM_CREDIT_1M", "NUM_CREDIT_3M",
                      "NUM_DEBIT_1M", "NUM_DEBIT_3M", "PARTY_RISK_RATING", "PCT_CASH_CREDIT_1M_M3",
                      "ROUND_AMOUNT_TXN_COUNT_6M", "TMP_RTO_DEP",
                      "TMP_RTO_WDL", "RTO_AVG_CREDIT_AMT_1M_3M",
                      "RTO_AVG_DEBIT_AMT_1M_3M", "RTO_CASH_CNT_CREDIT_3M", "RTO_CASH_CREDIT_3M",
                      "RTO_CREDIT_AMT_Q1_Q2", "RTO_CREDIT_CNT_Q1_Q2", "RTO_DEBIT_AMT_Q1_Q2",
                      "RTO_DEBIT_CNT_Q1_Q2", "RTO_DEBIT_CREDIT_1M", "RTO_DEBIT_CREDIT_3M",
                      "RTO_WIRE_CREDIT_1M_M3", "TMP_RTO_WCR", "RTO_WIRE_DEBIT_1M_M3",
                      "TMP_RTO_WDB", "TOTAL_MONTHS_OBSERVED", "TRANSACTIONS_COUNT_1M",
                      "TRANSACTIONS_COUNT_3M", "TRANSACTIONS_COUNT_6M", "TXN_DENSITY_SCORE_1M",
                      "TMP_TXN_ACC", "VELOCITY_ACCELERATION_RATIO", "WEEKEND_TXN_COUNT_6M"}
             }
          }
          casOut={caslib="&out_caslib.", name="_TEMP_PREP_STEP_", replace=true}
          saveState={caslib="&out_caslib.", name="&astore_name.", replace=true};

       table.alterTable /
          name="_TEMP_PREP_STEP_" caslib="&out_caslib."
          columns={
             {name="TMP_AGE_PARTY_AGE",         rename="STD_IMP_PARTY_AGE"},
             {name="STD_IMP_TMP_BL_STD_TXN",    rename="STD_IMP_BASELINE_STDDEV_TXN_COUN"},
             {name="STD_TMP_CHNL_VAR",           rename="STD_CHNL_BRNCH_VARIANCE_3M_APPRO"},
             {name="STD_TMP_DIST_ACC",           rename="STD_DISTINCT_ACCOUNTS_USED_6M_AP"},
             {name="STD_TMP_DIST_PROD",          rename="STD_DISTINCT_PRODUCT_TYPES_6M_AP"},
             {name="STD_IMP_TMP_DORM_MAG",       rename="STD_IMP_DORMANCY_BREACH_MAGNITUD"},
             {name="IMP_TMP_CASH_THRSH",         rename="IMP_IF_TOT_CASH_DEP_ABV_THRSHLD_"},
             {name="STD_TMP_RTO_DEP",            rename="STD_RTO_AMT_CASH_DEPOSIT_CREDIT_"},
             {name="STD_TMP_RTO_WDL",            rename="STD_RTO_AMT_CASH_WITHDRAWAL_DEBI"},
             {name="STD_TMP_RTO_WCR",            rename="STD_RTO_WIRE_CREDIT_TOTAL_CREDIT"},
             {name="STD_TMP_RTO_WDB",            rename="STD_RTO_WIRE_DEBIT_TOTAL_DEBIT_1"},
             {name="STD_TMP_TXN_ACC",            rename="STD_TXN_FREQUENCY_ACCELERATION_R"}
          };

       dataStep.runCode /
          code="
             data &out_caslib..&out_table.(copies=0);
                 set &out_caslib.._TEMP_PREP_STEP_(keep=
                     PARTY_NUMBER OBSERVATION_DATE IF_PEP IF_CORP IF_ACCOUNT_ACTIVE_1M IF_NEW_1W IF_NEW_1M
                     IF_NEW_3M IF_ACTIVE_FROM_DORMANT_1M NUM_DG IF_PEP_B_PARTY FLAG_JUMBO_CREDIT FLAG_JUMBO_DEBIT
                     IS_NEW_BY_TENURE IS_INSUFFICIENT_HISTORY IS_NEW_ACCOUNT_FLAG FLAG_DORMANCY_BREAKER
                     IMP_FLAG_EXTREME_FLOW_SPIKE IMP_FLAG_EXTREME_TXN_SPIKE IMP_IF_TOT_CASH_DEP_ABV_THRSHLD_
                     M_BASELINE_MEAN_TOTAL_FLOW M_BASELINE_MEAN_TXN_COUNT M_BASELINE_STDDEV_TXN_COUNT
                     M_CNT_CREDIT_B_PARTY_M1 M_CNT_CREDIT_B_PARTY_M2 M_CNT_DEBIT_B_PARTY_M1 M_CNT_DEBIT_B_PARTY_M2
                     M_CURRENT_MONTH_TOTAL_FLOW M_CURRENT_MONTH_TXN_COUNT M_DORMANCY_BREACH_MAGNITUDE
                     M_FLAG_EXTREME_FLOW_SPIKE M_FLAG_EXTREME_TXN_SPIKE M_IF_TOT_CASH_DEP_ABV_THRSHLD_1W
                     M_MAX_CREDIT_TO_MEAN_RATIO M_MAX_DEBIT_TO_MEAN_RATIO M_NUM_ACC_PARTY M_NUM_CC M_NUM_CORE
                     M_NUM_PRODUCTS M_PARTY_AGE M_ROUND_AMOUNT_RATIO_6M M_RTO_CREDIT_AMT_1M_2M M_RTO_DEBIT_AMT_1M_2M
                     M_WEEKEND_RATIO_6M M_Z_SCORE_CREDITS_AMOUNT M_Z_SCORE_DEBITS_AMOUNT M_Z_SCORE_TOTAL_FLOW
                     M_Z_SCORE_TXN_COUNT STD_ACCOUNT_TENURE_MONTHS STD_ACTIVE_MONTHS_COUNT LOG_AMT_CREDIT_3M
                     LOG_AMT_DEBIT_3M LOG_AVG_AMT_MONTHLY_CREDIT_3M LOG_AVG_AMT_MONTHLY_DEBIT_3M
                     LOG_AVG_CNT_MONTHLY_CREDIT_3M STD_AVG_CNT_MONTHLY_DEBIT_3M LOG_AVG_TXN_AMOUNT_6M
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
                     STD_IMP_Z_SCORE_TOTAL_FLOW STD_IMP_Z_SCORE_TXN_COUNT LOG_LARGEST_CREDIT_AMOUNT_6M
                     LOG_LARGEST_DEBIT_AMOUNT_6M STD_NUM_CREDIT_1M STD_NUM_CREDIT_3M STD_NUM_DEBIT_1M
                     STD_NUM_DEBIT_3M STD_PARTY_RISK_RATING STD_PCT_CASH_CREDIT_1M_M3 STD_ROUND_AMOUNT_TXN_COUNT_6M
                     STD_RTO_AMT_CASH_DEPOSIT_CREDIT_ STD_RTO_AMT_CASH_WITHDRAWAL_DEBI STD_RTO_AVG_CREDIT_AMT_1M_3M
                     STD_RTO_AVG_DEBIT_AMT_1M_3M STD_RTO_CASH_CNT_CREDIT_3M STD_RTO_CASH_CREDIT_3M
                     STD_RTO_CREDIT_AMT_Q1_Q2 STD_RTO_CREDIT_CNT_Q1_Q2 STD_RTO_DEBIT_AMT_Q1_Q2
                     STD_RTO_DEBIT_CNT_Q1_Q2 STD_RTO_DEBIT_CREDIT_1M STD_RTO_DEBIT_CREDIT_3M
                     STD_RTO_WIRE_CREDIT_1M_M3 STD_RTO_WIRE_CREDIT_TOTAL_CREDIT STD_RTO_WIRE_DEBIT_1M_M3
                     STD_RTO_WIRE_DEBIT_TOTAL_DEBIT_1 LOG_TOTAL_CREDITS_AMOUNT_1M LOG_TOTAL_CREDITS_AMOUNT_6M
                     LOG_TOTAL_DEBITS_AMOUNT_1M LOG_TOTAL_DEBITS_AMOUNT_6M STD_TOTAL_MONTHS_OBSERVED
                     STD_TRANSACTIONS_COUNT_1M STD_TRANSACTIONS_COUNT_3M STD_TRANSACTIONS_COUNT_6M
                     LOG_TXN_AMOUNT_STDDEV_6M STD_TXN_DENSITY_SCORE_1M STD_TXN_FREQUENCY_ACCELERATION_R
                     STD_VELOCITY_ACCELERATION_RATIO STD_WEEKEND_TXN_COUNT_6M
                 );
             run;
          ";
    quit;

    proc casutil;
       droptable casdata="_TEMP_LOG_STEP_" incaslib="&out_caslib." quiet;
       droptable casdata="_TEMP_PREP_STEP_" incaslib="&out_caslib." quiet;
       promote casdata="&out_table."   incaslib="&out_caslib." outcaslib="&out_caslib." drop;
       promote casdata="&astore_name." incaslib="&out_caslib." outcaslib="&out_caslib." drop;
       save    casdata="&astore_name." incaslib="&out_caslib." outcaslib="&out_caslib." replace;
    quit;

	/* -----------------------------------------------------------------
       DEDUP: Keep one row per (PARTY_NUMBER, OBSERVATION_DATE).
       Both source and destination stay in &out_caslib. (Public) to
       avoid cross-caslib errors. proc sort nodupkey is supported.
    ----------------------------------------------------------------- */
    proc sort data=&out_caslib..&out_table.
              out=&out_caslib.._TEMP_DEDUP_
              nodupkey;
        by PARTY_NUMBER OBSERVATION_DATE;
    run;

    proc casutil;
        droptable casdata="&out_table."   incaslib="&out_caslib." quiet;
        promote   casdata="_TEMP_DEDUP_"  incaslib="&out_caslib."
                  outcaslib="&out_caslib." casout="&out_table.";
    quit;

%mend build_dynamic_preprocessing;

%put NOTE: ============================================================;
%put NOTE: 0. LOADING SOURCE TABLE INTO CAS;
%put NOTE: ============================================================;

    proc casutil;
        droptable casdata="SAS_AD_FEATURES_AGG" incaslib="SASAD" quiet;
        load casdata="SAS_AD_FEATURES_AGG"
             incaslib="SASAD"
             casout="SAS_AD_FEATURES_AGG"
             outcaslib="SASAD"
             replace;
    quit;

%if &syscc. > 4 %then %do; %put ERROR: Failed to load SAS_AD_FEATURES_AGG. Aborting.; %abort; %end;


%put NOTE: ============================================================;
%put NOTE: 1. RUNNING PREPROCESSING  (single pass, all segments);
%put NOTE: ============================================================;
%build_dynamic_preprocessing(
    in_caslib=sasad,
    in_table=SAS_AD_FEATURES_AGG,
    out_caslib=Public,
    out_table=SAS_AD_FEATURES_PREP,
    astore_name=PREPROCESS_ASTORE
);

%if &syscc. > 4 %then %do; %put ERROR: Preprocessing failed.; %abort; %end;

cas mycas terminate;