internal import RemixMotor

/// Informações do motor nativo. A ponte completa (`MotorNativo`) entra na tarefa 5.3.
public enum VersaoDoMotor {
    public static var abi: Int { Int(rm_versao_abi()) }
}
