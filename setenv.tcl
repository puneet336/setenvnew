setenv.tcl
#!/usr/bin/tclsh
#
#1. read license matrix file and create a hash (readMatrixFile)
#2. derrive usecases and repopulate hash (addSpecialCases)
#3. lookup hash and get required variables. (setLicEnv)
#



set thishostname [info hostname]
set now [clock seconds]
set timenow [clock format $now -gmt 1 -format "%Y-%m-%d_%H:%M:%S"]
set currentModule [module-info name]

set ::logprefix "$thishostname $currentModule $now"

set ::siteinfoscriptpath "/tools/ampere/common/bin/site_info"
set ::validsitenames "den ash phx"

set admin_email "licadmin@amperecomputing.com"
set ::admincontactmessage "Please contact $admin_email"

#If debugging is required then set DEBUG_MODULEFILE in the environment!
set ::debug_modulefile 0
if {[info exists ::env(DEBUG_MODULEFILE)]} {
    set ::debug_modulefile $::env(DEBUG_MODULEFILE)
}


#if you wish to use your own license file then use SITE_LICENSE_MATRIX_FILEPATH
if {[info exists ::env(SITE_LICENSE_MATRIX_FILEPATH)]} {

    set ::site_license_matrix_filepath "$::env(SITE_LICENSE_MATRIX_FILEPATH)"
    if {![file exists $::site_license_matrix_filepath]} {
        puts stderr  "$::logprefix: ERROR! SITE_LICENSE_MATRIX_FILEPATH points to a file ($::site_license_matrix_filepath) that does not exist. "
        exit 1
    }
    #puts stderr "DEBUG $::site_license_matrix_filepath"
} else {
    set ::site_license_matrix_filepath "/config/modulefiles/site_license_matrix"
    #set ::site_license_matrix_filepath "/home/puneets/19012023/tclmodule/tools/site_license_matrix"
    #puts stderr "DEBUG $::site_license_matrix_filepath"
}

if {$::debug_modulefile} {
    puts stderr  "$::logprefix: using site license matrix file - ($::site_license_matrix_filepath)"
}




#Dependencies -
#script is tightly coupled with content and output of  ::siteinfoscriptpath and ::site_license_matrix_filepath.
#any change there will impact this script!

#Summary - The role of his function is to parse the matrix file and generate a hashmap containing the data within it, which is then returned locally.
#Detail -
#1. file poijted to by $::site_license_matrix_filepath will be read line by line, line should always start with Alphabet
#   a. line having VENDOR keyword will be ignored
#   b. line not having 5 words will be ignored.
#2. each line will be splitted and following information is obtained to create a multilevel hashmap
#           word1 -> Vendorname_<licenvype>
#                    word1.1 -> Vendorname
#                    word1.2 -> licenvype
#           word2 -> Sitename
#           word3 -> License filepath
#           word4 -> variable name
#           word5 -> variable value
#   hashmap = word1.1 {word2 {word1.2 {word4 word5}}}
proc readMatrixFile { } {
    set fname "readMatrixFile"
    if {$::debug_modulefile > 1} {
        puts stderr "$::logprefix: $fname start"
    }

    set fp [open $::site_license_matrix_filepath r]
    #reads bytes , file_data is a Tcl string, we dont need last \n
    set file_data [read -nonewline $fp]
    #create empty local hash, this is local variable.
    set license_matrix_hash [dict create]
    # Splits file_data string -> Tcl list
    set file_data [split $file_data "\n"]
    #get elements from Tcl list
    foreach line $file_data {
        #matches lines that meet both criteria -
        # 1. line must start with a alphabet followed by zero or more characters.
        # dont consider lines starting  VENDOR keyword , as the line indicates  header
        if {  [string match {[A-Za-z]} $line] && ! [string match "VENDOR" $line] } {
            #-all option specifies that all matches should be returned, you get only first word if you skip
            #-noline -> will convert string to list
            set  words [regexp  -all -inline {\S+} $line]
            #if we dont have 5 words inthis line , then the line / row is invalid, skip this line.
            if { [llength $words] != 5 } {
                continue
            }
            #word1 -> Vendorname_<licenvype>
            #word2 -> Sitename
            #word3 -> License filepath
            #word4 -> variable name
            #word5 -> variable value

            set vvendorname [lindex $words 0]
            set vsitename [lindex $words 1]

            #next,deduce the type of "vendorname" from the vendorname
            #example Cadence-AEEVAL should be classified as AEEVAL
            #        Cadence-FEEVAL should be classified as FEEVAL
            #        Cadence-EVAL    should be classified as EVAL
            #

            set vvendorname_list [split $vvendorname "-"]  ;# split the string into a list of elements
            set nElems [llength ${vvendorname_list}]
            if { $nElems == 1 } {
                set vvendorname [lindex ${vvendorname_list} 0]
                set vlicenvtype "PROD"
            } elseif { $nElems > 1 } {
                set vvendorname [lindex ${vvendorname_list} 0]  ;# get the first element

                set vvendorname_list [lrange ${vvendorname_list} 1 end]   ;# get the rest of the elements
                set vlicenvtype [join $vvendorname_list "-"]   ;# join the rest of the elements into a string with - between them

            } else {
                puts stderr "$::logprefix: $fname: ERROR while parsing line - ($line)"
                puts stderr "$::logprefix: $fname: the syntax of the Vendorname(first columns) in site_matrix_file should have a format Vendorname-LICENV. Please fix issues with file."
                exit 1
            }

            set vlicval [lindex $words 4]


            set vlicvarname [lindex $words 3]
            #we may have to set 2 variables to same values, i.e. SALT_LICENSE_SERVER, MGLS_LICENSE_FILE point to same value
            set vlicvarname_list [split $vlicvarname ","]  ;# split the string into a list of elements

            #now iterate over the list and add elements
            foreach vlicvarname ${vlicvarname_list} {
                dict set license_matrix_hash $vvendorname $vsitename ${vlicenvtype} $vlicvarname $vlicval
            }


        }
        #if condition ends
    }
    #for loop ends
    if {$::debug_modulefile > 1} {
        puts stderr "    $license_matrix_hash"
    }
    if {$::debug_modulefile > 1} {
        puts stderr "$::logprefix: $fname end"
    }

    return $license_matrix_hash
}


#Purpose - to  populate a global hash with ( ::license_matrix_hash ) having data for all usecases.
#Summary - This function  will populate a global hash with ( ::license_matrix_hash ) with content from readMatrixFile. along with the content , it will generate special cases like PROD_<licenvtype> and <licenvtype>_PROD cases in dictionary.
#
#Detail - we iterate the hash generated by readMatrixFile function
#we iterate the nested dictionary, and for each vendor's licenvtype ( eval , aeeval, feeval) we determine if there is a production vendor license available or not
#If production vendor license available then get "some data", which will be used in next steps. data is -
#                     prod_found = 1, prod_licval = value of the production licenv variable.
#If the loop is dealing with aeeval/eval/feeval license entry then add this entry as it is in ::license_matrix_hash,
#             and generate + add 3 addition entries -
#             1. PROD_(AEEVAL/FEEVAL/EVAL)
#             2. AEEVAL/FEEVAL/EVAL
#             3. (AEEVAL/FEEVAL/EVAL)_PROD
#If loop is dealing with prod license entry  , populate the data as it is.

proc addSpecialCases { hash } {
    set fname "addSpecialCases"
    if {$::debug_modulefile > 1} {
        puts stderr "$::logprefix: $fname: start"
    }
    #Ansys {Den {PROD {ANSYSLMD_LICENSE_FILE 1055@den-lic-01-2,1055@den-lic-02-2,1055@den-lic-03-2}}}
    #vendorname=Ansys , data1=Den {PROD {ANSYSLMD_LICENSE_FILE 1055@den-lic-01-2,1055@den-lic-02-2,1055@den-lic-03-2}}
    dict for {vvendorname shash1} $hash {
        #Den {PROD {ANSYSLMD_LICENSE_FILE 1055@den-lic-01-2,1055@den-lic-02-2,1055@den-lic-03-2}}
        #sitename=Den data2=PROD {ANSYSLMD_LICENSE_FILE 1055@den-lic-01-2,1055@den-lic-02-2,1055@den-lic-03-2}
        dict for {vsitename shash2} $shash1 {
            #PROD {ANSYSLMD_LICENSE_FILE 1055@den-lic-01-2,1055@den-lic-02-2,1055@den-lic-03-2}
            #licenv=PROD data3=ANSYSLMD_LICENSE_FILE 1055@den-lic-01-2,1055@den-lic-02-2,1055@den-lic-03-2
            dict for {vlicenvtype shash3} $shash2 {
                    #vlicenvtype=ANSYSLMD_LICENSE_FILE shash4=1055@den-lic-01-2,1055@den-lic-02-2,1055@den-lic-03-2
                    dict for {vlicvarname vlicval} $shash3 {

                        #check the production license information , and if it exists then set special cases for production
                        #Cadence-AE-Eval -> prodiction vendorname will be Cadence,
                        #Cadence -> production vendorname will be Cadence.
                        set prod_licval ""
                        set prod_found 0

                        set tmpd $hash
                        #we scan the nested dictionary to detect the production license value.
                        if {[dict exists $tmpd $vvendorname]} {
                            set tmpd [dict get $tmpd $vvendorname]

                            if {[dict exists  $tmpd $vsitename ]} {
                                set tmpd [dict get $tmpd $vsitename ]

                                if {[dict exists $tmpd "PROD"]} {
                                    set tmpd [dict get $tmpd  "PROD" ]

                                    if {[dict exists $tmpd $vlicvarname]} {
                                         set prod_licval [dict get $tmpd $vlicvarname]
                                         set prod_found 1
                                     }
                                }
                             }
                        }
                        if {[string equal "PROD" $vlicenvtype]} {
                            dict set ::amp_licensevar_ns::license_matrix_hash $vvendorname $vsitename "${vvendorname}-${vlicenvtype}" $vlicvarname $vlicval
                        } else {
                            dict set ::amp_licensevar_ns::license_matrix_hash  $vvendorname $vsitename "${vvendorname}-${vlicenvtype}" $vlicvarname $vlicval
                            if {$prod_found} {
                                dict set ::amp_licensevar_ns::license_matrix_hash $vvendorname $vsitename "${vvendorname}-PROD-${vlicenvtype}" $vlicvarname $prod_licval:$vlicval
                                dict set ::amp_licensevar_ns::license_matrix_hash $vvendorname $vsitename "${vvendorname}-${vlicenvtype}-PROD" $vlicvarname $vlicval:$prod_licval

                            }
                        }
                        #else ends
                    }
                    #vlicvarname loop
            }
            #vlicenvtype loop
        }
        #vsitename loop
    }
    #vvendorname noop
    if {$::debug_modulefile > 1} {
        puts stderr "$::amp_licensevar_ns::license_matrix_hash"
    }
    if {$::debug_modulefile > 1} {
        puts stderr "$::logprefix: $fname end"
    }
}
#addSpecialCases

#Purpose - to establish the value of the ::sitename variable.
#Summary: This value can either be obtained from the SITE_INFO environment variable or the /tools/ampere/common/bin/site_info script.
#Overview:
#If the SITE_INFO environment variable has been defined by the user, then the function will use the value provided by the user, and ::sitename will be set to the user-defined value.
#If the SITE_INFO environment variable is not defined, and if ::sitename has not been defined yet, then the function will retrieve the sitename (which can be either ash, phx, or den) from the first line of the site_info script.
#If the ::sitename variable has already been defined, then the function will take no action.

proc getSiteName { } {
    set fname "getSiteName"
    if {$::debug_modulefile > 1} {
        puts stderr "$::logprefix: $fname start"
    }

    if {[info exists ::env(SITE_INFO)]} {
        if {$::debug_modulefile} {
            puts stderr  "$::logprefix: detected site information($::env(SITE_INFO)) from environment variable(SITE_INFO)"
        }

        set sitename  $::env(SITE_INFO)

    } else {

        set status [catch {exec $::siteinfoscriptpath} output]
        if {$status == 0} {
        #here we trust the script output. If script runs fine, we should always get one of den,ash or phx. not zero values will give err/ some other output.
            set lines [split $output '\n']
            set line  [lindex $lines  0]
            set sitename  $line
        } else {
            puts stderr "$::logprefix: ERROR execution of ($::siteinfoscriptpath) failed, output - $output"
            puts stderr "$::logprefix: ERROR execution of ($::siteinfoscriptpath) unable to determine site. cannot continue. $::admincontactmessage"
            exit 1
        }

        #upvar won't create namespace variable that refers to procedure variable
        #so we need a temporary global variable , which we can access inside namespace or re can return sitename.
        #we are retrnng sitename.

    }
    if {$::debug_modulefile > 1} {
        puts stderr "$::logprefix: $fname end"
    }
    return $sitename
}

#Purpose - to determine the value of the licenvtype variable
##Summary: This value of this variable is determined in the following priority order -
#          1. LICENV environment variable will be scanned , if unable to detemine go to next step
#          2. If function was called with 3 arguments then second argument (potential licenv value) will be looked up in the third argumens( hash), lookup succesful then return the value else , go to next step
#          3. PROD will be returned.
proc getLicEnvTypeValue { args } {
    set fname "getLicEnvTypeValue"
    if {$::debug_modulefile > 1} {
        puts stderr "$::logprefix: $fname start"
    }

    set numArgs [llength $args]
    if {$numArgs == 2} {
       #here LICENV will take precedence over what you want to set via argument
        set vendorname [lindex $args 0]
        set hash [lindex $args 1]
        if {$::debug_modulefile} {
        puts stderr "$::logprefix:$fname: INFO passed ($numArgs) args , vendorname=$vendorname , hash=<not printed>"
        }
    } elseif { $numArgs == 3 } {

        set vendorname [lindex $args 0]
        set hash [lindex $args 1]
        set user_licenvtype [lindex $args 2]

        if {$::debug_modulefile} {
        puts stderr "$::logprefix:$fname: INFO passed ($numArgs) args , vendorname=$vendorname user_licenvtype=$user_licenvtype hash=<not printed>"
        }
    } else {
        puts stderr "$::logprefix:$fname: ERROR got ($numArgs) arguments for getLicEnvTypeValue. Only 2 or 3 parameters are allowed"
        exit 1
    }

    #we have vendorname or vendorname,licenvtype,hash
    #first we will check in LICENV and we will get the first match vendorname_*, this method is deliberate as we expect only 1 type of setting per vendor.
    #example - LICENV=Cadence_AEEVAL:Cadence_FEEVAL:Keysight_EVAL <- invalid,
    #example - LICENV=Cadence_FEEVAL:Keysight_EVAL <- valid

    set tmpval ""
    if {[info exists ::env(LICENV)]} {
        if {$::debug_modulefile} {
        puts stderr  "$::logprefix:$fname: INFO detected license information($::env(LICENV)) from environment variable(LICENV)"
        }
        set values [split $::env(LICENV)  ":"]

        foreach value $values {
            if {[string match "${vendorname}-*" $value  ]} {
                set licenvtype ${value}
                break
            }
        }

        #if value is not dicovered from scan of LICENV , thrn go to next step.
        if {![info exists licenvtype]} {
            if {$::debug_modulefile} {
            puts stderr  "$::logprefix:$fname: INFO LICENV is set but did not find special case setting for vendor=(${vendorname}),site =($::amp_licensevar_ns::sitename)  in the (LICENV=$::env(LICENV))."
            }
        } else {
              #if value is dicovered from scan of LICENV , then validate it!

              if {![dict exists $hash $licenvtype ]}  {
                   if {$::debug_modulefile} {
                   puts stderr  "$::logprefix:$fname: INFO ($licenvtype) is not a valid special case for vendor=(${vendorname}) ,site =($::amp_licensevar_ns::sitename)."
                   }
                   if {$::debug_modulefile > 1 } {
                   puts stderr $hash
                   }
                   unset licenvtype

              }
        }
    }
    #check 1 ends.
    #in the block above we tried setting licenvtype . Incase we were unable to set, we Will fallback to either -
    #    PROD setting - if 2 args were passed.
    #    third arg setting  - if 3 args were passed

    if {![info exists licenvtype]} {
        if {$::debug_modulefile} {
        puts stderr  "$::logprefix:$fname: INFO unable to figure out licenvtype setting information from LICENV variable (${tmpval}) for vendor=(${vendorname}) ,site =($::amp_licensevar_ns::sitename)."
        }
        #
        if {[info exists user_licenvtype]} {
            set licenvtype $user_licenvtype
            if {$::debug_modulefile} {
            puts stderr  "$::logprefix:$fname:  trying user supplied licenctype value-> ${user_licenvtype}"
            }

            if {![dict exists $hash $licenvtype ]}  {
                   if {$::debug_modulefile} {
                   puts stderr  "$::logprefix:$fname: WARN user supplied argument ($licenvtype) not found in hash. ($licenvtype) did not have a valid special case setting for vendor=(${vendorname}) ,site =($::amp_licensevar_ns::sitename)., please check site_matrix_file ($::site_license_matrix_filepath)"
                   }
                   if {$::debug_modulefile > 1 } {
                   puts stderr $hash
                   }
                   unset licenvtype
            }

        }
        }

    #check 2 ends


    if {![info exists licenvtype]} {
            if {$::debug_modulefile} {
            puts stderr  "$::logprefix:$fname:  unable to obtain licenvtype from LICENV and user_licenvtype"
            puts stderr  "$::logprefix:$fname:   falling back to value -> ${vendorname}-PROD"
            }
            set licenvtype ${vendorname}-PROD
            if {![dict exists $hash $licenvtype ]}  {
                puts stderr "$::logprefix:$fname: ERROR Unable to find production license server information for vendor (${vendorname}) , site ($::amp_licensevar_ns::sitename). Please add  entry in the ($::site_license_matrix_filepath). Cannot continue. $::admincontactmessage"
                exit 1
            }
    }
    #check3 ends


    if {$::debug_modulefile > 1} {
        puts stderr "$::logprefix:$fname: end"
    }
    return $licenvtype
}







#step 1: get / detect site -> ::sitename
if {![info exists ::amp_licensevar_ns::sitename]} {
    if {$::debug_modulefile} {
    puts stderr "$::logprefix: sitename information not found in  amp_licensevar_ns namespace. getting via site_info script/SITE_INFO variable"
    }
    set retval [getSiteName]
    namespace eval amp_licensevar_ns {
        set sitename $retval
    }
} else {
    if {$::debug_modulefile} {
    puts stderr "$::logprefix: sitename information found in  amp_licensevar_ns namespace."
    }
}


#step 2:  discover/set  ::license_matrix_hash
if { ! [info exists ::amp_licensevar_ns::license_matrix_hash]  } {
    if {$::debug_modulefile} {
    puts stderr "$::logprefix: license_matrix_hash not found in amp_licensevar_ns namespace. loading license data hash from from file "
    }
    set hash [readMatrixFile]
    namespace eval amp_licensevar_ns {
        set license_matrix_hash [dict create]
    }
    #puts stderr $hash
    #
    #local variable hash will be used to populate ::license_matrix_hash using addSpecialCases function.
    #like PROD_AEEVAL, PROD_FEEVAL, PROD_EVAL ....
    #puts stderr $hash
    #puts stderr $::amp_licensevar_ns::license_matrix_hash
    addSpecialCases $hash
    #puts stderr $::amp_licensevar_ns::license_matrix_hash

} else {
   if {$::debug_modulefile} {
   puts stderr "$::logprefix: license_matrix_hash data found in  amp_licensevar_ns namespace"
   }
}


#Purpose: lookup the hash and set required variable in environment from the license_matrix_hash
proc setLicEnv {args} {
    set fname "setLicEnv"
    if {$::debug_modulefile > 1} {
        puts stderr "$::logprefix:$fname: start"
    }



    set numArgs [llength $args]
    if {$numArgs == 1 || $numArgs == 2 } {
        set vendorname [lindex $args 0]
    } else {
        puts stderr "$::logprefix:$fname: ERROR this function can be called with either 1 or 2 arguments"
        puts stderr "$::logprefix:$fname: Usage example - setLicEnv Cadence   "
        puts stderr "$::logprefix:$fname:                 setLicEnv Cadence  Cadence-AEEVAL"
        puts stderr "$::logprefix:$fname: Cannot continue. $::admincontactmessage"
        exit 1
    }


    if {$::debug_modulefile} {
        puts stderr "$::logprefix:$fname: reading site_matrix_hash using vendorname=$vendorname site=$::amp_licensevar_ns::sitename "
    }
    #subsethash=Ansys {Den {PROD {ANSYSLMD_LICENSE_FILE 1055@den-lic-01-2,1055@den-lic-02-2,1055@den-lic-03-2}}}
    set subsethash $::amp_licensevar_ns::license_matrix_hash
    if {$::debug_modulefile > 1 } {
        puts stderr "$subsethash"
    }

    #puts stderr $subsethash

    if { ! [info exists vendorname ] } {
        puts stderr "$::logprefix:$fname: ERROR vendorname variable definition seems to be missing in the module file. for list of vendornames please check ($::site_license_matrix_filepath). $::admincontactmessage"
        exit 1
    }

    #StepA: lookup vendorname
    #subsethash = Cadence {Den {PROD {ANSYSLMD_LICENSE_FILE 1055@den-lic-01-2,1055@den-lic-02-2,1055@den-lic-03-2}}}
    if {[dict exists $subsethash $vendorname ]} {
        set subsethash [dict get $subsethash $vendorname]
    } else {
        puts stderr "$::logprefix:$fname: ERROR Unable to get vendor ($vendorname) information from license data hash. Is vendor record missing from ($::site_license_matrix_filepath) ?. $::admincontactmessage"
        exit 1
    }


    #StepB: lookup sitename
    #subsethash=Den {PROD {ANSYSLMD_LICENSE_FILE 1055@den-lic-01-2,1055@den-lic-02-2,1055@den-lic-03-2}}
    if {[dict exists $subsethash $::amp_licensevar_ns::sitename ]} {
        set subsethash [dict get $subsethash $::amp_licensevar_ns::sitename]
    } else {
        puts stderr "$::logprefix:$fname: ERROR Unable to get vendor ($vendorname) information for site ($::amp_licensevar_ns::sitename) from hash or ($::site_license_matrix_filepath) file.  Cannot continue. $::admincontactmessage"
        exit 1
    }


    #StepC: Determine licenvtype
    if {$numArgs == 1 } {
       #if LICENV is not provided, then generate $vendorname_PROD as return value.
        set licenvtype [getLicEnvTypeValue $vendorname $subsethash ]

    } elseif {$numArgs == 2} {
       #here LICENV will take precedence over what you want to set via argument
        set licenvtype [lindex $args 1]
        set licenvtype [getLicEnvTypeValue $vendorname $subsethash ${licenvtype}]
    } else {
        puts stderr "$::logprefix:$fname: ERROR this function can be called with either 1 or 2 arguments"
        puts stderr "$::logprefix:$fname: Usage - setLicEnv Cadence   "
        puts stderr "$::logprefix:$fname:         setLicEnv Cadence  Cadence-AEEVAL."
        puts stderr "$::logprefix:$fname: Cannot continue. $::admincontactmessage"
        exit 1
    }

    #StepD: lookup licenvtype
    #subsethash=PROD {ANSYSLMD_LICENSE_FILE 1055@den-lic-01-2,1055@den-lic-02-2,1055@den-lic-03-2}
    if {[dict exists $subsethash $licenvtype]} {
        set subsethash [dict get $subsethash $licenvtype]
    } else {
        puts stderr "$::logprefix:$fname: ERROR Unable to get vendor ($vendorname) information for site ($::amp_licensevar_ns::sitename), (LICENV=$licenvtype) from hash, please check and add (${licenvtype}) information in ($::site_license_matrix_filepath).  Cannot continue. $::admincontactmessage"
    }

    #StepE: set whateaver you get
    #subsethash = ANSYSLMD_LICENSE_FILE 1055@den-lic-01-2,1055@den-lic-02-2,1055@den-lic-03-2

    foreach {var val} $subsethash {
        append-path $var $val
        #puts stderr "$var = $val"
    }

    if {$::debug_modulefile > 1} {
        puts stderr "$::logprefix:$fname: end"
    }

 }
#setLicEnv
#setLicEnv "Cadence" "Cadence-AEEVL"
#setLicEnv "Cadence"
