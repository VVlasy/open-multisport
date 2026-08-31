# ---------------------------------------------------------------------------
# kotlinx.serialization
#
# These are the rules published by the kotlinx.serialization project. They
# matter more than usual here: the R8 bundled with AGP 8.13 cannot parse the
# metadata produced by Kotlin 2.4 (it logs "An error occurred when parsing
# kotlin metadata" during minification), so R8's Kotlin-aware handling is not
# available and the keep rules have to be complete on their own.
# ---------------------------------------------------------------------------
-keepattributes RuntimeVisibleAnnotations,AnnotationDefault

# Keep the generated serializer for every @Serializable class.
-if @kotlinx.serialization.Serializable class **
-keepclassmembers class <1> {
    static <1>$Companion Companion;
}

# Keep the serializer() of @Serializable classes' companions.
-if @kotlinx.serialization.Serializable class ** {
    static **$* *;
}
-keepclassmembers class <2>$<3> {
    kotlinx.serialization.KSerializer serializer(...);
}

# @Serializable objects.
-if @kotlinx.serialization.Serializable class ** {
    public static ** INSTANCE;
}
-keepclassmembers class <1> {
    public static <1> INSTANCE;
    kotlinx.serialization.KSerializer serializer(...);
}

# The generated *$$serializer classes themselves, including nested ones such as
# CheckInCredential$Rotating$$serializer.
-keep,includedescriptorclasses class **$$serializer { *; }

# The sealed CheckInCredential hierarchy is resolved through @SerialName
# discriminators, so the classes may be renamed but must not be removed.
-keep class app.openmultisport.core.model.CheckInCredential { *; }
-keep class app.openmultisport.core.model.CheckInCredential$* { *; }

-dontnote kotlinx.serialization.**
